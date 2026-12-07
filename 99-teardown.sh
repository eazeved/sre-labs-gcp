#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"

step_banner "99 - Full Teardown (Avoid Ongoing GCP Costs)" \
  "Uninstall Helm releases, destroy Terraform-managed GCP resources via Terrakube, stop local Terrakube Docker Compose, and verify zero billable resources remain."

if [[ "${CONFIRM_DESTROY:-no}" != "yes" ]]; then
  read -r -p "Destroy all lab resources in ${PROJECT_ID} (${REGION}) and stop local Terrakube? [y/N]: " ans
  if [[ ! "$ans" =~ ^[Yy]$ ]]; then
    log_info "Aborted teardown."
    exit 0
  fi
fi

# 1. Remove Kubernetes workloads first so GCP LoadBalancers/disks are cleanly released
if kubectl cluster-info >/dev/null 2>&1; then
  log_info "Uninstalling Helm releases and lab namespaces..."
  kubectl delete -f "${REPO_ROOT}/k8s/argocd/sample-app.yaml" --ignore-not-found >/dev/null 2>&1 || true
  helm uninstall kube-prometheus -n monitoring >/dev/null 2>&1 || true
  helm uninstall kyverno -n kyverno >/dev/null 2>&1 || true
  helm uninstall argocd -n argocd >/dev/null 2>&1 || true
  kubectl delete namespace apps backstage monitoring kyverno argocd --ignore-not-found >/dev/null 2>&1 || true
fi

# 2. Terraform destroy via Terrakube
if [[ -d "${REPO_ROOT}/terraform/.terraform" ]] && check_terrakube_discovery; then
  log_info "Running terraform destroy..."
  terraform -chdir="${REPO_ROOT}/terraform" destroy -auto-approve \
    -var="project_id=${PROJECT_ID}" \
    -var="region=${REGION}" \
    -var="cluster_name=${CLUSTER_NAME}" || log_warn "Terraform destroy encountered warnings; verify GCP resources below."
else
  log_warn "Terrakube or .terraform not initialized; skipping terraform destroy."
fi

# 3. Stop local Terrakube Docker Compose stack
if [[ -f "${TERRACKUBE_DIR}/docker-compose/docker-compose.yml" ]]; then
  log_info "Stopping local Terrakube Docker Compose stack and volumes..."
  docker compose -f "${TERRACKUBE_DIR}/docker-compose/docker-compose.yml" down -v --remove-orphans >/dev/null 2>&1 || true
fi

# 4. Verify zero billable resources remain
log_info "Verifying remaining GKE clusters and Cloud Run services..."
gcloud container clusters list --project="$PROJECT_ID"
gcloud run services list --project="$PROJECT_ID" --region="$REGION"

step_footer \
  "gcloud container clusters list --project=${PROJECT_ID} && gcloud run services list --project=${PROJECT_ID}" \
  "Always delete Kubernetes Services/Helm releases before Terraform destroy so orphaned LoadBalancers or PVCs do not block VPC teardown or accrue silent charges." \
  "rm -rf ${REPO_ROOT}/.terrakube ${REPO_ROOT}/.secrets ${REPO_ROOT}/terraform/.terraform"
