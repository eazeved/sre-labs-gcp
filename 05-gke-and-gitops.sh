#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"

step_banner "05 - GKE Autopilot, ArgoCD (GitOps) & Kyverno Policies" \
  "Fetch GKE Autopilot credentials, install ArgoCD and Kyverno via Helm (idempotent), and apply baseline GitOps and Pod Security policies."

# 1. Connect kubectl to GKE Autopilot
log_info "Fetching GKE Autopilot credentials for ${CLUSTER_NAME} (${REGION})..."
gcloud container clusters get-credentials "$CLUSTER_NAME" \
  --region "$REGION" \
  --project "$PROJECT_ID"
kubectl get nodes

# 2. Install/upgrade ArgoCD
log_info "Adding/updating ArgoCD Helm repo..."
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update >/dev/null

log_info "Installing/upgrading ArgoCD in namespace 'argocd'..."
helm upgrade --install argocd argo/argo-cd \
  --namespace argocd \
  --create-namespace \
  --set server.service.type=ClusterIP \
  --set configs.params."server\.insecure"=true \
  --wait --timeout 8m
log_ok "ArgoCD is running."

# 3. Install/upgrade Kyverno
log_info "Adding/updating Kyverno Helm repo..."
helm repo add kyverno https://kyverno.github.io/kyverno/ >/dev/null 2>&1 || true
helm repo update >/dev/null

log_info "Installing/upgrading Kyverno in namespace 'kyverno'..."
helm upgrade --install kyverno kyverno/kyverno \
  --namespace kyverno \
  --create-namespace \
  --set admissionController.replicas=1 \
  --wait --timeout 8m
log_ok "Kyverno is running."

# 4. Apply baseline Kyverno policy and ArgoCD sample app
log_info "Applying Kyverno baseline ClusterPolicy..."
kubectl apply -f "${REPO_ROOT}/k8s/kyverno/require-labels-and-nonroot.yaml"

log_info "Applying ArgoCD sample Application (podinfo)..."
kubectl apply -f "${REPO_ROOT}/k8s/argocd/sample-app.yaml"

step_footer \
  "kubectl get applications -n argocd && kubectl get clusterpolicies" \
  "Kyverno starts in Audit mode to surface non-compliant workloads without breaking deployments, while ArgoCD enforces declarative GitOps reconciliation." \
  "kubectl delete -f ${REPO_ROOT}/k8s/argocd/sample-app.yaml --ignore-not-found && helm uninstall kyverno -n kyverno && helm uninstall argocd -n argocd"
