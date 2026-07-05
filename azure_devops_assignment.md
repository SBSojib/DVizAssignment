### Backend / DevOps Engineering Take-Home Exercise

---

## 1. Overview & Goal

In this assignment you will take a simple Python FastAPI service (provided below), containerize it, deploy two instances on Azure, and set up routing so each client is consistently served by its own container. You will also implement rate limiting and basic monitoring.


- Each client is always routed to the same container (sticky routing). Each container only serves one client, so one container per client.
- A client that fires more than 5 requests per minute is blocked with HTTP 429.
- An API endpoint that is called more than 4 times per minute is blocked with HTTP 429.
- Logs and request counters are visible in Azure Monitor / Application Insights or equivalent.

---

## 2. Provided Source Code

You are given the following FastAPI application. You do not need to modify it, but you may add middleware or instrumentation if needed.

**main.py**

```python
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel
from typing import Dict
import os

app = FastAPI()
store: Dict[str, str] = {}
INSTANCE_ID = os.getenv('INSTANCE_ID', 'instance-1')

class Item(BaseModel):
    value: str

@app.post('/items/{key}')
def set_item(key: str, item: Item):
    store[key] = item.value
    return {'key': key, 'value': item.value, 'served_by': INSTANCE_ID}

@app.get('/items/{key}')
def get_item(key: str):
    if key not in store:
        raise HTTPException(status_code=404, detail='Key not found')
    return {'key': key, 'value': store[key], 'served_by': INSTANCE_ID}

@app.get('/health')
def health():
    return {'status': 'ok', 'instance': INSTANCE_ID}
```

The `INSTANCE_ID` environment variable lets you tell which container handled the request. Set it to `instance-1` and `instance-2` in your two deployments.

---

## 3. Architecture 

Assume only two clients in this setup.

### 3.1 Containers (the service layer)

- Build a Docker image from the provided source code.
- Run two containers (instances) on Azure. You can use Azure Container Instances (ACI) for simplicity — it is free-tier eligible.
- Each container must have a different `INSTANCE_ID` so you can tell them apart.

### 3.2 Gateway / Proxy (the routing layer)

You need something in front of the two containers that can:

- Identify the client (by IP address and/or a username in the HTTP request header such as `X-Client-ID`).
- Always send a particular client to the same container (sticky routing / session affinity).
- Enforce rate limits before the request reaches the container.


### 3.3 Monitoring (the observability layer)

Enable basic observability so a reviewer can see real data:

- HTTP request count per client and per endpoint.
- Number of 429 (rate-limited) responses.
- Container health status.

Recommended: Azure Monitor + Log Analytics Workspace (both are free for low volumes). You may also use Application Insights or simply write structured JSON logs that are visible in the Azure portal.

---

## 4. Detailed Requirements

### 4.1 Containerization

| # | Requirement | Expected Outcome |
|---|---|---|
| C-1 | Build the docker image. |
| C-2 | Push the image to a container registry (Docker Hub or Azure Container Registry free tier). | Image is publicly pullable or your Azure resources can pull it. |
| C-3 | Deploy two container instances on Azure, each with a different `INSTANCE_ID`. | `GET /health` on each returns the correct instance ID. |

### 4.2 Routing & Sticky Sessions

| # | Requirement | Expected Outcome |
|---|---|---|
| R-1 | Requests that include the header `X-Client-ID: client-a` are always routed to `instance-1`. | 
| R-2 | Requests with `X-Client-ID: client-b` are always routed to `instance-2`. |  |
| R-3 | If no `X-Client-ID` header is present, route by source IP (any consistent strategy is fine). | Same IP always hits the same instance. |

### 4.3 Rate Limiting

| # | Requirement | Expected Outcome |
|---|---|---|
| L-1 | Per-client limit: no more than 5 requests per minute per unique client (`X-Client-ID` or IP). | The 6th request within 60 seconds returns HTTP 429 with a clear error message. |
| L-2 | Per-endpoint limit: no more than 4 requests per minute total across all clients for each endpoint path (e.g. `POST /items/{key}` counted separately from `GET /items/{key}`). | The 5th request to the same endpoint path in 60 seconds returns HTTP 429. |
| L-3 | After the rate-limit window resets (60 seconds), requests are accepted again. | Client can send requests normally after waiting 60 seconds. |
| L-4 | The 429 response body is JSON: `{"error": "rate_limit_exceeded", "retry_after_seconds": N}`. | Response body matches this schema. |

### 4.4 Monitoring & Logging

| # | Requirement | Expected Outcome |
|---|---|---|
| M-1 | Every request is logged with: timestamp, client ID, endpoint, HTTP method, response status code, and which container served it. | Logs are visible in the Azure portal or via `az cli`. |
| M-2 | A counter metric tracks total requests per client per endpoint. | You can query or display a chart showing request counts. |
| M-3 | A counter metric tracks total 429 responses. | You can show how many rate-limit events occurred. |
| M-4 | Container health is visible (running / stopped). | Portal or CLI shows both containers as running. |

---

## 5. What to Submit


1. **Dockerfile** — to build the service image.
2. **Infrastructure-as-Code files** — ARM template, Bicep, Terraform, or `az` CLI shell script to provision all Azure resources.
3. **Gateway configuration** — APIM policy XML,  or equivalent, or Azure Application Gateway with routing and rate-limit rules.
4. **A short write-up**:
   - Architecture diagram or description of what you built.
   - How to deploy and test the solution end-to-end.
5. **Test script or curl commands** that demonstrate routing and rate limiting.

---

## 6. Note on running the source code

### 6.1 Contents of requirements.txt:

    fastapi
    uvicorn[standard]
    pydantic

### 6.2 Create a virtual enviroment
    python -m venv venv

    Linux:
    source venv/bin/activate

    Windows:
    venv\Scripts\activate
### 6.3 Install dependencies
    
    pip install -r requirements.txt

### 6.4 Run the app
  
    uvicorn main:app --host 0.0.0.0 --port 8000 --reload
    


