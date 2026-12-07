#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"

step_banner "01 - Prerequisites, GCP APIs & Service Accounts" \
  "Validate macOS CLI tools, enable required GCP APIs in ${PROJECT_ID} (${REGION}), initialize Monitoring service identity, and create the terrakube-runner SA + key."

# 1. Check macOS prerequisites
REQUIRED_CMDS=(gcloud terraform docker kubectl helm mkcert jq curl git)
MISSING=()
for cmd in "${REQUIRED_CMDS[@]}"; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    MISSING+=("$cmd")
  fi
done

if (( ${#MISSING[@]} > 0 )); then
  log_warn "Missing tools: ${MISSING[*]}"
  if command -v brew >/dev/null 2>&1; then
    log_info "Install on macOS with: brew install ${MISSING[*]}"
  fi
  exit 1
fi
log_ok "All macOS CLI prerequisites are installed."

# 2. Verify Docker daemon is running
if ! docker info >/dev/null 2>&1; then
  log_err "Docker daemon is not running. Start Docker Desktop / OrbStack and retry."
  exit 1
fi
log_ok "Docker daemon is reachable."

# 3. Configure gcloud project and cheapest US region
gcloud config set project "$PROJECT_ID" >/dev/null
gcloud config set compute/region "$REGION" >/dev/null
log_ok "Configured gcloud project=${PROJECT_ID}, region=${REGION}."

# 4. Verify billing is enabled
BILLING_ENABLED="$(gcloud billing projects describe "$PROJECT_ID" --format='value(billingEnabled)' 2>/dev/null || echo "False")"
if [[ "$BILLING_ENABLED" != "True" ]]; then
  log_err "Billing is not enabled on ${PROJECT_ID}. Link a billing account before continuing."
  exit 1
fi
log_ok "Billing is active on ${PROJECT_ID}."

# 5. Enable required GCP APIs (idempotent)
APIS=(
  container.googleapis.com
  artifactregistry.googleapis.com
  cloudbuild.googleapis.com
  run.googleapis.com
  monitoring.googleapis.com
  logging.googleapis.com
  aiplatform.googleapis.com
  iam.googleapis.com
  cloudresourcemanager.googleapis.com
  serviceusage.googleapis.com
)
log_info "Enabling GCP APIs (idempotent)..."
gcloud services enable "${APIS[@]}" --project="$PROJECT_ID" >/dev/null
log_ok "All required GCP APIs enabled."

# 6. Pitfall fix: Create Monitoring notification service identity before Terraform creates alert channels
log_info "Ensuring Cloud Monitoring service identity exists..."
gcloud beta services identity create \
  --service=monitoring.googleapis.com \
  --project="$PROJECT_ID" >/dev/null 2>&1 || \
gcloud services identity create \
  --service=monitoring.googleapis.com \
  --project="$PROJECT_ID" >/dev/null
log_ok "Monitoring service identity ready."

# 7. Create terrakube-runner SA & IAM bindings (idempotent)
if ! gcloud iam service-accounts describe "$SA_EMAIL" --project="$PROJECT_ID" >/dev/null 2>&1; then
  log_info "Creating service account ${SA_EMAIL}..."
  gcloud iam service-accounts create "$SA_NAME" \
    --display-name="Terrakube Remote Runner" \
    --project="$PROJECT_ID" >/dev/null
else
  log_ok "Service account ${SA_EMAIL} already exists."
fi

ROLES=(
  roles/container.admin
  roles/artifactregistry.admin
  roles/cloudbuild.builds.editor
  roles/run.admin
  roles/monitoring.admin
  roles/iam.serviceAccountUser
  roles/iam.serviceAccountAdmin
  roles/resourcemanager.projectIamAdmin
  roles/aiplatform.user
  roles/compute.networkAdmin
  roles/storage.admin
)
for role in "${ROLES[@]}"; do
  gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:${SA_EMAIL}" \
    --role="$role" \
    --condition=None \
    --quiet >/dev/null
done
log_ok "IAM roles bound to ${SA_EMAIL}."

# 8. Generate SA key only if missing
mkdir -p "$SECRETS_DIR"
chmod 700 "$SECRETS_DIR"
if [[ ! -f "$SA_KEY_FILE" ]]; then
  log_info "Creating JSON key at ${SA_KEY_FILE}..."
  gcloud iam service-accounts keys create "$SA_KEY_FILE" \
    --iam-account="$SA_EMAIL" \
    --project="$PROJECT_ID" >/dev/null
  chmod 600 "$SA_KEY_FILE"
else
  log_ok "Key already exists at ${SA_KEY_FILE} (skipping creation)."
fi

step_footer \
  "gcloud services list --enabled --project=${PROJECT_ID} | grep -E 'container|run|aiplatform|monitoring'" \
  "Pre-creating the Cloud Monitoring service identity avoids race conditions when Terraform provisions notification channels, and scoping terrakube-runner to explicit roles keeps remote execution auditable." \
  "gcloud iam service-accounts delete ${SA_EMAIL} --project=${PROJECT_ID} && rm -f ${SA_KEY_FILE}"
