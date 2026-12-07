import os
from typing import Any, Optional

import httpx
from fastapi import FastAPI
from google import genai
from google.genai import types
from kubernetes import client as k8s_client
from kubernetes import config as k8s_config
from pydantic import BaseModel

PROJECT_ID = os.getenv("GOOGLE_CLOUD_PROJECT", "gcp-sre-lab-eazevedo")
LOCATION = os.getenv("GOOGLE_CLOUD_LOCATION", "global")
GEMINI_MODEL = os.getenv("GEMINI_MODEL", "gemini-2.5-flash")
PROMETHEUS_URL = os.getenv("PROMETHEUS_URL", "")

app = FastAPI(title="SRE Copilot (Vertex AI Gemini + Grounding)")


class AskRequest(BaseModel):
    question: str
    namespace: str = "apps"
    promql: Optional[str] = "up"


def _get_k8s_v1() -> Optional[k8s_client.CoreV1Api]:
    try:
        k8s_config.load_incluster_config()
        return k8s_client.CoreV1Api()
    except Exception:
        try:
            k8s_config.load_kube_config()
            return k8s_client.CoreV1Api()
        except Exception:
            return None


def tool_list_unhealthy_pods(namespace: str) -> dict[str, Any]:
    """Read-only GKE tool: lists pods not in Running/Succeeded phase."""
    v1 = _get_k8s_v1()
    if v1 is None:
        return {"status": "unavailable", "reason": "No in-cluster or kubeconfig Kubernetes credentials configured."}
    pods = v1.list_namespaced_pod(namespace=namespace)
    unhealthy = [
        {
            "name": p.metadata.name,
            "phase": p.status.phase,
            "reason": p.status.reason,
        }
        for p in pods.items
        if p.status.phase not in ("Running", "Succeeded")
    ]
    return {"namespace": namespace, "total_pods": len(pods.items), "unhealthy_pods": unhealthy}


def tool_get_recent_events(namespace: str, limit: int = 10) -> dict[str, Any]:
    """Read-only GKE tool: fetches recent Kubernetes Warning events."""
    v1 = _get_k8s_v1()
    if v1 is None:
        return {"status": "unavailable", "reason": "No Kubernetes credentials configured."}
    events = v1.list_namespaced_event(namespace=namespace)
    warnings = [
        {
            "object": e.involved_object.name,
            "reason": e.reason,
            "message": e.message,
        }
        for e in events.items[-limit:]
        if e.type == "Warning"
    ]
    return {"namespace": namespace, "warning_events": warnings}


def tool_query_prometheus(promql: str) -> dict[str, Any]:
    """Read-only Prometheus tool: executes an instant PromQL GET query."""
    if not PROMETHEUS_URL:
        return {"status": "unavailable", "reason": "PROMETHEUS_URL is not set."}
    try:
        resp = httpx.get(f"{PROMETHEUS_URL.rstrip('/')}/api/v1/query", params={"query": promql}, timeout=5.0)
        resp.raise_for_status()
        return resp.json()
    except Exception as exc:
        return {"status": "error", "reason": str(exc)}


@app.get("/healthz")
def healthz() -> dict[str, str]:
    return {"status": "ok", "model": GEMINI_MODEL, "project": PROJECT_ID}


@app.post("/ask")
def ask_copilot(req: AskRequest) -> dict[str, Any]:
    """Wrapper agent: gathers read-only GKE + Prometheus telemetry, then calls Gemini with Google Search grounding."""
    k8s_pods = tool_list_unhealthy_pods(req.namespace)
    k8s_events = tool_get_recent_events(req.namespace)
    prom_data = tool_query_prometheus(req.promql or "up")

    system_prompt = (
        "You are a senior SRE Copilot. Analyze the provided read-only GKE and Prometheus "
        "telemetry, and use Google Search grounding for up-to-date GCP, Kubernetes, Kyverno, "
        "or ArgoCD troubleshooting steps. Be concise and actionable."
    )
    user_content = (
        f"Question: {req.question}\n\n"
        f"Read-only GKE Pods ({req.namespace}): {k8s_pods}\n"
        f"Read-only GKE Warning Events: {k8s_events}\n"
        f"Read-only Prometheus ({req.promql}): {prom_data}\n"
    )

    genai_client = genai.Client(vertexai=True, project=PROJECT_ID, location=LOCATION)
    response = genai_client.models.generate_content(
        model=GEMINI_MODEL,
        contents=user_content,
        config=types.GenerateContentConfig(
            system_instruction=system_prompt,
            tools=[types.Tool(google_search=types.GoogleSearch())],
            temperature=0.2,
        ),
    )

    citations: list[dict[str, str]] = []
    if response.candidates and response.candidates[0].grounding_metadata:
        chunks = response.candidates[0].grounding_metadata.grounding_chunks or []
        for chunk in chunks:
            if chunk.web:
                citations.append({"title": chunk.web.title or "", "uri": chunk.web.uri or ""})

    return {
        "answer": response.text,
        "citations": citations,
        "telemetry": {
            "gke_pods": k8s_pods,
            "gke_events": k8s_events,
            "prometheus": prom_data,
        },
    }
