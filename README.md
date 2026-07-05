# Sticky Routing on Azure — FastAPI + Azure API Management + Container Apps

A take-home assignment implemented with **managed Azure services**. Azure API
Management is the gateway (sticky routing + rate limiting), and the two FastAPI
instances run as separate Azure Container Apps pulling private images from Azure
Container Registry. Everything is provisioned with Terraform in `infra/`.

For deploy and test instructions, see **[DEPLOYMENT_&_TEST_GUIDE.md](DEPLOYMENT_&_TEST_GUIDE.md)**.

## Architecture

```
Client
  │  https://<apim-name>.azure-api.net
  ▼
Azure API Management (Developer_1)
  │   • resolves client identity (X-Client-ID or caller IP)
  │   • sticky routing to a backend
  │   • per-client + per-endpoint rate limiting (429 JSON)
  │   • adds X-Resolved-Client-ID / X-Selected-Instance
  │
  ├──▶ Azure Container App: app-instance-1  (INSTANCE_ID=instance-1)
  └──▶ Azure Container App: app-instance-2  (INSTANCE_ID=instance-2)

Supporting resources:
  Azure Container Registry (private, MI + AcrPull)
  Log Analytics Workspace  ◀── Container Apps stdout/stderr
  Application Insights      ◀── APIM diagnostics
```

- **Azure API Management (Developer_1)** — the managed gateway. All routing and
  rate limiting live in an APIM policy (`infra/apim-policy.xml.tftpl`).
- **Two Azure Container Apps** — `app-instance-1` and `app-instance-2`, each a
  *separate* Container App (not one multi-container app), each pinned to exactly
  **one replica** so "one container per client" holds.
- **Azure Container Registry (Basic)** — private image store. Admin credentials
  are disabled; Container Apps pull with a user-assigned managed identity that
  holds the `AcrPull` role.
- **Log Analytics + Application Insights** — Container Apps console logs flow to
  Log Analytics; APIM diagnostics flow to Application Insights.

### Public ingress note

For demo reliability the two Container Apps keep **public ingress enabled**, but
**APIM is the intended public entry point** for this assignment. In production
the Container Apps should use **internal ingress** with a VNet-integrated
Container Apps environment so they are reachable only from APIM (and APIM
placed on the VNet). That adds a VNet/subnet and networking config, so it is
intentionally left out of this evaluation build.

## Repository layout

- `app/` — the provided FastAPI item store (`POST/GET /items/{key}`,
  `GET /health`), reads `INSTANCE_ID`, plus JSON logging middleware.
- `infra/` — Terraform for the full Azure architecture (APIM policy, Container
  Apps, ACR, monitoring).

## Design decisions

- **Managed gateway.** APIM Developer_1 handles routing and rate limiting with a
  policy (`infra/apim-policy.xml.tftpl`).
- **Why Developer_1 (not Consumption).** The assignment needs `rate-limit-by-key`
  with custom counter keys (per resolved client identity and per method+operation).
  The Developer tier supports this; the Consumption tier does not support the
  exact custom-key rate limiting required here. Developer tier is also fine for
  non-production/evaluation.
- **Separate Container Apps at 1 replica** so each instance is a single container
  and sticky routing maps cleanly to a distinct app.
- **Private ACR + managed identity** instead of admin creds or public images.
- **Terraform** for repeatable, reviewable infrastructure.
- **Resource-group budget alert** — APIM Developer_1 bills continuously while
  provisioned (~$50/month). A budget alert (`azurerm_consumption_budget_resource_group`)
  emails at 20% and 50% actual spend and 100% forecasted spend so free credit is
  not silently exceeded. Configure `budget_contact_emails` in `terraform.tfvars`.

## Assignment requirement mapping

| Requirement | Implementation |
|---|---|
| Two containers / instances | `app-instance-1`, `app-instance-2` (separate Container Apps, same image) |
| Different `INSTANCE_ID` | `instance-1` / `instance-2` via env vars |
| Sticky routing | APIM policy: `client-a`→instance-1, `client-b`→instance-2, else IP-based hash |
| Per-client rate limit (5/min) | APIM `rate-limit-by-key`, counter-key = resolved client identity |
| Per-endpoint rate limit (4/min) | APIM `rate-limit-by-key`, counter-key = method + operation |
| 429 JSON body | APIM `on-error` returns `{"error":"rate_limit_exceeded","retry_after_seconds":N}` |
| Monitoring | Log Analytics (container logs) + Application Insights (APIM diagnostics) |
| Infrastructure as Code | Terraform in `infra/` |

## APIM policy behavior (`infra/apim-policy.xml.tftpl`)

**1. Resolve client identity** — use `X-Client-ID` only when it is `client-a` or
`client-b`; otherwise fall back to the caller IP (`context.Request.IpAddress`).
Missing, empty, and unknown header values all use IP. If neither a valid header
nor a caller IP is available, APIM returns HTTP 400 with
`{"error":"client_identity_required"}`.

**2. Sticky routing:**

- `X-Client-ID: client-a` → `app-instance-1`
- `X-Client-ID: client-b` → `app-instance-2`
- No valid header → deterministic hash of the caller IP (sum of char codes mod
  2) → the same IP always lands on the same instance.

The chosen backend is selected with `set-backend-service backend-id=...`, which
targets the APIM named backend for that Container App.

**3. Rate limiting** (two independent `rate-limit-by-key` policies):

- **Per-client:** `calls=5`, `renewal-period=60`, counter-key = resolved client
  identity.
- **Per-endpoint:** `calls=4`, `renewal-period=60`, counter-key =
  `method + operation`. Because APIM matches the request to an operation,
  `GET /items/apple` and `GET /items/banana` both count as the `get-item`
  operation (`GET /items/{key}`); `POST /items/{key}` and `GET /health` are
  counted separately.

**4. 429 response** — when either limit trips, APIM jumps to the `on-error`
section (filtered on `RateLimitExceeded`) and returns:

```json
{"error":"rate_limit_exceeded","retry_after_seconds":N}
```

with `Content-Type: application/json`. `N` comes from the policy's
`retry-after` variable when available, falling back to `60`.

**5. Response headers** — `X-Resolved-Client-ID` and `X-Selected-Instance` are
added on both success and 429 responses so routing is observable.
