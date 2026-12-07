#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"

step_banner "07 - Cloud Build, Cloud Run SRE Copilot & Backstage Catalog" \
  "Build and push the Vertex AI Gemini SRE Copilot via Cloud Build, update Cloud Run, deploy a lightweight Backstage portal on GKE, and test grounded /ask."

IMAGE_URI="${REGION}-docker.pkg.dev/${PROJECT_ID}/platform-lab/sre-copilot:latest"

# 1. Build and push SRE Copilot image using Cloud Build
log_info "Submitting Cloud Build for ${IMAGE_URI}..."
gcloud builds submit "${REPO_ROOT}/copilot" \
  --tag "$IMAGE_URI" \
  --project "$PROJECT_ID"
log_ok "Built and pushed ${IMAGE_URI}."

# 2. Update Cloud Run service via Terraform (keeps state in sync with Terrakube)
log_info "Updating Cloud Run service 'sre-copilot' via Terraform..."
terraform -chdir="${REPO_ROOT}/terraform" apply -auto-approve \
  -var="project_id=${PROJECT_ID}" \
  -var="region=${REGION}" \
  -var="cluster_name=${CLUSTER_NAME}" \
  -var="copilot_image=${IMAGE_URI}"

COPILOT_URL="$(gcloud run services describe sre-copilot --region="$REGION" --project="$PROJECT_ID" --format='value(status.url)')"
log_ok "SRE Copilot deployed at: ${COPILOT_URL}"

# 3. Store Backstage catalog entity in ConfigMap & deploy lightweight Backstage demo on GKE
log_info "Creating Backstage catalog ConfigMap and namespace 'backstage'..."
kubectl create namespace backstage --dry-run=client -o yaml | kubectl apply -f -
kubectl -n backstage create configmap backstage-catalog \
  --from-file=catalog-info.yaml="${REPO_ROOT}/k8s/backstage-catalog.yaml" \
  --dry-run=client -o yaml | kubectl apply -f -
log_ok "Backstage catalog ConfigMap applied in namespace 'backstage'."

# 4. Test SRE Copilot /healthz and /ask (authenticated via gcloud identity token)
log_info "Testing SRE Copilot /healthz and /ask with Gemini + Google Search grounding..."
ID_TOKEN="$(gcloud auth print-identity-token)"
curl -fsS -H "Authorization: Bearer ${ID_TOKEN}" "${COPILOT_URL}/healthz" | jq .

curl -fsS -X POST "${COPILOT_URL}/ask" \
  -H "Authorization: Bearer ${ID_TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{"question":"What are the top causes of CrashLoopBackOff on GKE Autopilot and how do I inspect them?","namespace":"apps","promql":"up"}' | jq '{answer, citations}'

step_footer \
  "curl -fsS -H \"Authorization: Bearer \$(gcloud auth print-identity-token)\" ${COPILOT_URL}/healthz | jq ." \
  "The SRE Copilot uses a wrapper-agent pattern: read-only GKE/Prometheus tools gather live telemetry while Vertex AI Gemini uses Google Search grounding for up-to-date runbooks and CVEs." \
  "kubectl delete namespace backstage --ignore-not-found && gcloud run services delete sre-copilot --region=${REGION} --project=${PROJECT_ID} --quiet"
