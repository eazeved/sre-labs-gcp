#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"

step_banner "04 - Terraform Plan & Apply (Remote Execution via Terrakube)" \
  "Verify script 03 completed, then run remote terraform plan and apply to provision GKE Autopilot, Artifact Registry, Cloud Run, and Cloud Monitoring SLOs."

# 1. Pitfall check: Script 03 must have succeeded before script 04
if [[ ! -f "$STEP03_MARKER" ]] || [[ ! -d "${REPO_ROOT}/terraform/.terraform" ]]; then
  log_err "Script 03 has not completed (missing .terraform or ${STEP03_MARKER}). Run ./03-terrakube-config-and-login.sh first."
  exit 1
fi

if ! check_terrakube_discovery; then
  log_err "${TERRACKUBE_API_URL}/.well-known/terraform.json is not returning valid JSON."
  exit 1
fi

CREDS_FILE="${HOME}/.terraform.d/credentials.tfrc.json"
if [[ ! -f "$CREDS_FILE" ]] || ! jq -e --arg h "$TERRACKUBE_API_HOST" '.credentials[$h].token != null' "$CREDS_FILE" >/dev/null 2>&1; then
  log_err "Missing Terraform login token for ${TERRACKUBE_API_HOST}. Run ./03-terrakube-config-and-login.sh."
  exit 1
fi
log_ok "Pre-flight checks passed (script 03 complete, Terrakube API healthy)."

# 2. Remote plan
log_info "Running remote terraform plan..."
terraform -chdir="${REPO_ROOT}/terraform" plan \
  -var="project_id=${PROJECT_ID}" \
  -var="region=${REGION}" \
  -var="cluster_name=${CLUSTER_NAME}"

# 3. Remote apply (GKE Autopilot takes ~5-8 minutes on first creation)
APPLY_ARGS=(
  -var="project_id=${PROJECT_ID}"
  -var="region=${REGION}"
  -var="cluster_name=${CLUSTER_NAME}"
)
if [[ "${AUTO_APPROVE:-false}" == "true" ]]; then
  APPLY_ARGS+=(-auto-approve)
fi

log_info "Running remote terraform apply..."
terraform -chdir="${REPO_ROOT}/terraform" apply "${APPLY_ARGS[@]}"
log_ok "Terraform apply completed via Terrakube."

step_footer \
  "terraform -chdir=${REPO_ROOT}/terraform output" \
  "Remote execution streams logs to the CLI while executing inside Terrakube's executor container, decoupling laptop architecture (Apple Silicon) from provider execution." \
  "terraform -chdir=${REPO_ROOT}/terraform destroy -var=project_id=${PROJECT_ID} -var=region=${REGION}"
