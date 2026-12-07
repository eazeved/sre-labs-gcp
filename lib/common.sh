#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

export PROJECT_ID="${GCP_PROJECT_ID:-gcp-sre-lab-eazevedo}"
export REGION="${GCP_REGION:-us-central1}"
export CLUSTER_NAME="${GKE_CLUSTER_NAME:-lab-autopilot}"
export TF_ORG="${TERRAKUBE_ORG:-lab}"
export TF_WORKSPACE="${TERRAKUBE_WORKSPACE:-lab-dev}"
export TERRACKUBE_API_HOST="${TERRAKUBE_API_HOST:-terrakube-api.localhost}"
export TERRACKUBE_API_URL="https://${TERRACKUBE_API_HOST}"
export TERRACKUBE_DIR="${REPO_ROOT}/.terrakube"
export SA_NAME="terrakube-runner"
export SA_EMAIL="${SA_NAME}@${PROJECT_ID}.iam.gserviceaccount.com"
export SECRETS_DIR="${REPO_ROOT}/.secrets"
export SA_KEY_FILE="${SECRETS_DIR}/terrakube-runner-key.json"
export STEP03_MARKER="${REPO_ROOT}/.secrets/.step03_done"

log_info()  { printf "\033[1;34m[INFO]\033[0m %s\n" "$*"; }
log_ok()    { printf "\033[1;32m[OK]\033[0m %s\n" "$*"; }
log_warn()  { printf "\033[1;33m[WARN]\033[0m %s\n" "$*"; }
log_err()   { printf "\033[1;31m[ERR]\033[0m %s\n" "$*" >&2; }

step_banner() {
  local title="$1"
  local goal="$2"
  printf "\n====================================================================\n"
  printf "STEP: %s\n" "$title"
  printf "GOAL: %s\n" "$goal"
  printf "====================================================================\n"
}

step_footer() {
  local verify_cmd="$1"
  local key_takeaway="$2"
  local cleanup_cmd="$3"
  printf '\n%s\n' "--------------------------------------------------------------------"
  printf 'VERIFY:       %s\n' "$verify_cmd"
  printf 'KEY TAKEAWAY: %s\n' "$key_takeaway"
  printf 'CLEANUP:      %s\n' "$cleanup_cmd"
  printf '%s\n' "--------------------------------------------------------------------"
}

require_cmd() {
  local cmd="$1"
  if ! command -v "$cmd" >/dev/null 2>&1; then
    log_err "Missing required command: $cmd"
    return 1
  fi
}

check_terrakube_discovery() {
  local url="${TERRACKUBE_API_URL}/.well-known/terraform.json"
  local body
  body="$(curl -fsS --max-time 5 "$url" 2>/dev/null || true)"
  if [[ -z "$body" ]] || ! printf '%s' "$body" | jq -e 'type == "object"' >/dev/null 2>&1; then
    return 1
  fi
  return 0
}
