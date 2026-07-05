# Deployment & Testing Guide

Step-by-step instructions to provision and test the Dviz Assignment Azure stack
using Terraform. Commands below use **PowerShell** on Windows; use `curl.exe`
(not `curl`, which is a PowerShell alias).

Covers API/routing tests (**§2**) and monitoring verification with **KQL** in
the Azure portal (**§3**, assignment requirements M-1 – M-4).

> **Cost warning:** API Management **Developer_1** bills continuously while
> provisioned (~$50/month). Always run `terraform destroy` when finished. See
> [README.md](README.md) for architecture and design context.

## Prerequisites

| Tool | Purpose |
|---|---|
| [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) | Login and ACR authentication |
| [Terraform](https://developer.hashicorp.com/terraform/install) ≥ 1.5 | Infrastructure provisioning |
| [Docker Desktop](https://www.docker.com/products/docker-desktop/) | Build and push the app image to ACR |

```powershell
az login
az account show   # confirm the correct subscription is active
```

---

## 1. Deploy infrastructure

### Step 1.1 — Configure variables

```powershell
cd infra
Copy-Item terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars` and set at least:

- `apim_publisher_email` — a real email (required by Azure for APIM)
- `budget_contact_emails` — where budget alerts are sent

### Step 1.2 — Initialize Terraform

```powershell
terraform init
```

### Step 1.3 — Create ACR first (targeted apply)

Container Apps need an image in ACR before they can start. Create the registry
first (~1–2 minutes):

```powershell
terraform apply `
  -target="azurerm_resource_group.this" `
  -target="azurerm_container_registry.this"
```

Type `yes` when prompted.

### Step 1.4 — Build and push the app image

Get the ACR login server:

```powershell
$acr = terraform output -raw acr_login_server
```

Requires Docker Desktop to be **running**.

```powershell
az acr login --name ($acr.Split('.')[0])
docker build --platform linux/amd64 -t "$acr/dviz-fastapi-app:v1" ..\app
docker push "$acr/dviz-fastapi-app:v1"
```

Verify the image exists:

```powershell
az acr repository show-tags --name ($acr.Split('.')[0]) --repository dviz-fastapi-app -o table
```

You should see tag `v1`.

### Step 1.5 — Deploy the full stack

```powershell
terraform apply -var "image_tag=v1"
```

Type `yes`. **API Management takes ~30–45 minutes** to provision — this is
normal.

### Step 1.6 — Get outputs

```powershell
terraform output
terraform output -raw apim_gateway_url
```

Save the `apim_gateway_url` — it is the public entry point for all API traffic
(e.g. `https://apim-dviz-assignment-dev-xxxx.azure-api.net`).

---

## 2. Test endpoints

Set a variable for convenience (replace with your actual URL from `terraform output`):

```powershell
$u = terraform output -raw apim_gateway_url
```

> On PowerShell always use **`curl.exe`**, not `curl`.

### 2.1 — Health and sticky routing

**client-a → instance-1**

```powershell
curl.exe -i "$u/health" -H "X-Client-ID: client-a"
```

**client-b → instance-2**

```powershell
curl.exe -i "$u/health" -H "X-Client-ID: client-b"
```

**No header or unknown `X-Client-ID` (routes by caller IP hash, stays consistent)**

```powershell
curl.exe -i "$u/health"
curl.exe -i "$u/health" -H "X-Client-ID: client-c"
```

Only `client-a` and `client-b` are accepted from the header; anything else falls back to the caller IP.

Check response headers:

- `X-Resolved-Client-ID` — resolved client identity
- `X-Selected-Instance` — `instance-1` or `instance-2`

Check response body, e.g. `{"status":"ok","instance":"instance-1"}`.

### 2.2 — Items API (POST and GET)

**Create an item** — use single quotes around JSON on PowerShell:

```powershell
curl.exe -i -X POST "$u/items/foo" -H "X-Client-ID: client-a" -H "Content-Type: application/json" -d '{"value":"hello"}'
```

Expected: HTTP 200 with `{"key":"foo","value":"hello","served_by":"instance-1"}`.

**Read the item**

```powershell
curl.exe -i "$u/items/foo" -H "X-Client-ID: client-a"
```

**Read a missing key (404)**

```powershell
curl.exe -i "$u/items/does-not-exist" -H "X-Client-ID: client-a"
```

### 2.3 — Rate limiting

**Per-endpoint limit (4 calls/min on the same operation)**

Rapidly hit `/health` with the same client:

```powershell
1..7 | ForEach-Object {
  curl.exe -s -o NUL -w "Request $_ -> HTTP %{http_code}`n" "$u/health" -H "X-Client-ID: client-a"
}
```

Expect: first 4 return `200`, then `429` with body:

```json
{"error":"rate_limit_exceeded","retry_after_seconds":60}
```

**Per-client limit (5 calls/min across different operations)**

Wait 60 seconds after the test above, then run 6 different calls with the same
`X-Client-ID`:

```powershell
curl.exe -s -o NUL -w "health -> %{http_code}`n" "$u/health" -H "X-Client-ID: client-a"
curl.exe -s -o NUL -w "post -> %{http_code}`n" -X POST "$u/items/a" -H "X-Client-ID: client-a" -H "Content-Type: application/json" -d '{"value":"1"}'
curl.exe -s -o NUL -w "post -> %{http_code}`n" -X POST "$u/items/b" -H "X-Client-ID: client-a" -H "Content-Type: application/json" -d '{"value":"2"}'
curl.exe -s -o NUL -w "get -> %{http_code}`n" "$u/items/a" -H "X-Client-ID: client-a"
curl.exe -s -o NUL -w "get -> %{http_code}`n" "$u/items/b" -H "X-Client-ID: client-a"
curl.exe -s -o NUL -w "health -> %{http_code}`n" "$u/health" -H "X-Client-ID: client-a"
```

The 6th call should return `429`.

### 2.4 — Optional: direct Container App URLs

These bypass APIM (no routing or rate limits) — useful only to confirm each app
is healthy:

```powershell
terraform output -raw app_instance_1_url
terraform output -raw app_instance_2_url

curl.exe -i "$(terraform output -raw app_instance_1_url)/health"
curl.exe -i "$(terraform output -raw app_instance_2_url)/health"
```

---

## 3. Test monitoring & logging (M-1 – M-4)

Assignment section **4.4 Monitoring & Logging** has four requirements. This stack
implements them as follows:

| Req | What collects the data | Where to query |
|-----|------------------------|----------------|
| M-1 | FastAPI JSON middleware → Container Apps stdout | Log Analytics → `ContainerAppConsoleLogs_CL` |
| M-1 (429s) | APIM diagnostics → Application Insights | Same workspace → `AppRequests` |
| M-2 | Same container logs (aggregate in KQL) | `ContainerAppConsoleLogs_CL` |
| M-3 | APIM returns 429 before the backend | `AppRequests` |
| M-4 | Container Apps platform state | `ContainerAppSystemLogs_CL` + Azure Portal / CLI |

### Before you query

1. **Run section 2 first** — send health, items, and rate-limit traffic so there is
   data to query.
2. **Wait 2–5 minutes** after traffic for Log Analytics ingestion.
3. Open the workspace created by Terraform:

```powershell
cd infra
terraform output -raw log_analytics_workspace_name
```

**Azure Portal:** search for **Log Analytics workspaces** → open the workspace
above → **Logs** → paste a query → **Run**.

> Application Insights is workspace-based (`application_insights_name` output).
> APIM gateway telemetry appears in the **`AppRequests`** table in this same
> workspace — you do not need a separate query UI.

---

### M-1 — Every request logged with timestamp, client ID, endpoint, method, status, container

The FastAPI app writes one JSON line per request to stdout (see `app/main.py`).
Container Apps forwards stdout to Log Analytics.

**Query — all required fields (requests that reached a container):**

```kql
ContainerAppConsoleLogs_CL
| where TimeGenerated > ago(1h)
| where Log_s has "app_request"
| extend log = parse_json(Log_s)
| project
    timestamp   = coalesce(tostring(log.timestamp), tostring(TimeGenerated)),
    client_id   = tostring(log.client_id),
    endpoint    = tostring(log.path),
    method      = tostring(log.method),
    status_code = toint(log.status_code),
    container   = tostring(log.instance_id),
    duration_ms = todouble(log.duration_ms),
    container_app = ContainerAppName_s
| order by timestamp desc
```

**What to verify:** Each row has all six required fields. `container` is
`instance-1` or `instance-2`; `container_app` is `ca-dviz-assignment-dev-app1`
or `...-app2`.

**Query — gateway-level view (includes 429 rate limits that never hit a container):**

```kql
AppRequests
| where TimeGenerated > ago(1h)
| project
    timestamp   = TimeGenerated,
    operation   = Name,
    url         = Url,
    method      = strcat(split(Name, " ")[0]),  // APIM Name is often "GET /health"
    status_code = ResultCode,
    duration_ms = DurationMs,
    success     = Success
| order by timestamp desc
```

**What to verify:** Requests from section 2 appear with HTTP method, URL/path,
and status code. Rate-limited calls show `status_code == 429` here even though
they do not appear in container stdout logs.

---

### M-2 — Counter metric: total requests per client per endpoint

Derive request counts from the structured container logs (same source as M-1).

**Query — request counts per client × endpoint × method:**

```kql
ContainerAppConsoleLogs_CL
| where TimeGenerated > ago(1h)
| where Log_s has "app_request"
| extend log = parse_json(Log_s)
| summarize RequestCount = count() by
    client_id = tostring(log.client_id),
    endpoint  = tostring(log.path),
    method    = tostring(log.method)
| order by RequestCount desc
```

**Query — time series chart (pin to a workbook or dashboard):**

```kql
ContainerAppConsoleLogs_CL
| where TimeGenerated > ago(1h)
| where Log_s has "app_request"
| extend log = parse_json(Log_s)
| summarize RequestCount = count() by
    client_id = tostring(log.client_id),
    endpoint  = tostring(log.path),
    bin(TimeGenerated, 5m)
| render timechart
```

**What to verify:** After running section 2, counts increase — e.g. several
`/health` calls for `client-a`, POST/GET pairs for `/items/foo`. Use **Chart**
or **Pin to dashboard** in the portal to satisfy “display a chart”.

---

### M-3 — Counter metric: total 429 (rate-limit) responses

429 responses are returned by **APIM** in the policy `on-error` block. They are
recorded in Application Insights / `AppRequests`, not in container stdout.

**Prerequisite:** Run the rate-limit test in [§2.3](#23--rate-limiting) so at
least one 429 is generated.

**Query — total 429 count:**

```kql
AppRequests
| where TimeGenerated > ago(1h)
| where ResultCode == 429
| summarize RateLimitEvents = count()
```

**Query — 429 breakdown over time:**

```kql
AppRequests
| where TimeGenerated > ago(1h)
| where ResultCode == 429
| summarize RateLimitEvents = count() by bin(TimeGenerated, 5m)
| render timechart
```

**Query — 429 by operation (which endpoint was throttled):**

```kql
AppRequests
| where TimeGenerated > ago(1h)
| where ResultCode == 429
| summarize RateLimitEvents = count() by operation = Name, url = Url
| order by RateLimitEvents desc
```

**What to verify:** `RateLimitEvents` is greater than zero after the §2.3 test.
If zero, re-run the burst of `/health` calls and wait another 2–5 minutes.

---

### M-4 — Container health visible (running / stopped)

**Option A — KQL: recent activity from both Container Apps**

If both apps are running and serving traffic, each name appears with recent logs:

```kql
ContainerAppConsoleLogs_CL
| where TimeGenerated > ago(30m)
| summarize
    LastLog     = max(TimeGenerated),
    MessageCount = count()
  by ContainerAppName_s
| order by ContainerAppName_s asc
```

Expect two rows (`...-app1` and `...-app2`) with a recent `LastLog` after
section 2 traffic.

**Option B — KQL: replica count from platform metrics**

```kql
AzureMetrics
| where TimeGenerated > ago(1h)
| where ResourceProvider == "MICROSOFT.APP"
| where ResourceType == "CONTAINERAPPS/CONTAINERAPPS"
| where MetricName == "Replicas"
| summarize RunningReplicas = max(Total) by Resource
| order by Resource asc
```

Expect `RunningReplicas == 1` for each Container App resource.

**Option C — KQL: provisioning / health system events**

```kql
ContainerAppSystemLogs_CL
| where TimeGenerated > ago(24h)
| where ContainerAppName_s has "app1" or ContainerAppName_s has "app2"
| where Reason_s in ("ContainerReady", "ReplicaReady", "Scaling")
| project TimeGenerated, ContainerAppName_s, Reason_s, Message_s
| order by TimeGenerated desc
| take 20
```

**Option D — Azure Portal (no KQL)**

1. Portal → **Container Apps** → open `ca-dviz-assignment-dev-app1` → **Overview**
   shows **Running**.
2. Repeat for `ca-dviz-assignment-dev-app2`.

**Option E — Azure CLI**

```powershell
$rg = terraform output -raw resource_group_name
az containerapp list -g $rg --query "[].{name:name, status:properties.runningStatus, replicas:properties.template.scale}" -o table
```

Both apps should show `Running` with `minReplicas` / `maxReplicas` of 1.

---

## Quick reference

| Phase | Command | Approx. time |
|---|---|---|
| Configure | `Copy-Item terraform.tfvars.example terraform.tfvars` | 2 min |
| Init | `terraform init` | 1 min |
| ACR only | `terraform apply -target=...` | 2 min |
| Push image | `docker build` + `docker push` | 3–5 min |
| Full deploy | `terraform apply -var "image_tag=v1"` | 30–45 min |
| Test API | `curl.exe` against `apim_gateway_url` | as needed |
| Test monitoring | KQL in Log Analytics workspace (§3) | 5–10 min |
