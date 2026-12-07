#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"

step_banner "06 - Observability: Prometheus and Cloud Monitoring SLOs" \
  "Install lightweight kube-prometheus-stack on GKE Autopilot and verify Prometheus targets alongside GCP Cloud Monitoring SLOs and Alert Policies."

helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
helm repo update >/dev/null

log_info "Installing/upgrading kube-prometheus-stack in namespace 'monitoring'..."
helm upgrade --install kube-prometheus prometheus-community/kube-prometheus-stack \
  --namespace monitoring \
  --create-namespace \
  --set grafana.enabled=false \
  --set alertmanager.enabled=true \
  --set prometheus.prometheusSpec.retention=2d \
  --set prometheus.prometheusSpec.resources.requests.cpu=100m \
  --set prometheus.prometheusSpec.resources.requests.memory=512Mi \
  --set kubeStateMetrics.enabled=true \
  --set nodeExporter.enabled=false \
  --wait --timeout 10m
log_ok "Prometheus stack installed in 'monitoring'."

log_info "Checking Prometheus /api/v1/targets..."
kubectl -n monitoring port-forward svc/kube-prometheus-kube-prome-prometheus 19090:9090 >/dev/null 2>&1 &
PF_PID=$!
trap 'kill ${PF_PID} >/dev/null 2>&1 || true' EXIT
sleep 3

curl -fsS "http://localhost:19090/api/v1/targets" | jq '.status, (.data.activeTargets | length)'
kill "$PF_PID" >/dev/null 2>&1 || true
trap - EXIT

log_info "Listing Cloud Monitoring SLOs for sre-copilot-service..."
gcloud monitoring slos list --service=sre-copilot-service --project="$PROJECT_ID" \
  --format="table(displayName,goal,rollingPeriod)"

log_info "Listing Cloud Monitoring Alert Policies..."
gcloud alpha monitoring policies list --project="$PROJECT_ID" \
  --format="table(displayName,enabled)"

step_footer \
  "kubectl get pods -n monitoring && gcloud monitoring slos list --service=sre-copilot-service --project=${PROJECT_ID}" \
  "Combining in-cluster Prometheus (high-cardinality pod/app metrics) with Cloud Monitoring SLOs (error-budget burn and 5xx alerting) separates operational debugging from user-facing reliability." \
  "helm uninstall kube-prometheus -n monitoring && kubectl delete namespace monitoring --ignore-not-found"
