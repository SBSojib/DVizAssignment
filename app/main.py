import json
import os
import sys
import time
from datetime import datetime, timezone
from typing import Dict

from fastapi import FastAPI, HTTPException, Request
from pydantic import BaseModel

app = FastAPI()
store: Dict[str, str] = {}
INSTANCE_ID = os.getenv("INSTANCE_ID", "instance-1")


class Item(BaseModel):
    value: str


def _log(payload: dict) -> None:
    """Write a single structured JSON line to stdout."""
    print(json.dumps(payload), file=sys.stdout, flush=True)


@app.middleware("http")
async def logging_middleware(request: Request, call_next):
    start = time.perf_counter()
    response = await call_next(request)
    duration_ms = round((time.perf_counter() - start) * 1000, 2)

    client_id = request.headers.get("X-Client-ID") or "unknown"
    _log(
        {
            "event": "app_request",
            "timestamp": datetime.now(timezone.utc).isoformat(),
            "instance_id": INSTANCE_ID,
            "client_id": client_id,
            "method": request.method,
            "path": request.url.path,
            "status_code": response.status_code,
            "duration_ms": duration_ms,
        }
    )
    return response


@app.post("/items/{key}")
def set_item(key: str, item: Item):
    store[key] = item.value
    return {"key": key, "value": item.value, "served_by": INSTANCE_ID}


@app.get("/items/{key}")
def get_item(key: str):
    if key not in store:
        raise HTTPException(status_code=404, detail="Key not found")
    return {"key": key, "value": store[key], "served_by": INSTANCE_ID}


@app.get("/health")
def health():
    return {"status": "ok", "instance": INSTANCE_ID}
