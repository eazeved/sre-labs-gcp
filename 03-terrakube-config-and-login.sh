#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"

step_banner "03 - Terrakube Config, terraform login & terraform init" \
  "Verify Terrakube API discovery, authenticate Terraform CLI, provision org '${TF_ORG}' and remote workspace '${TF_WORKSPACE}', upload GOOGLE_CREDENTIALS, and run terraform init."

# 1. Pitfall check: Verify discovery endpoint returns JSON before continuing
if ! check_terrakube_discovery; then
  log_err "${TERRACKUBE_API_URL}/.well-known/terraform.json is not returning valid JSON. Run ./02-terrakube-up.sh first."
  exit 1
fi
log_ok "Verified ${TERRACKUBE_API_URL}/.well-known/terraform.json returns JSON."

# 2. Authenticate Terraform CLI (idempotent)
CREDS_FILE="${HOME}/.terraform.d/credentials.tfrc.json"
TOKEN=""
if [[ -f "$CREDS_FILE" ]]; then
  TOKEN="$(jq -r --arg h "$TERRACKUBE_API_HOST" '.credentials[$h].token // empty' "$CREDS_FILE")"
fi

if [[ -z "$TOKEN" ]]; then
  log_info "Running 'terraform login ${TERRACKUBE_API_HOST}' (default local Dex login: admin@example.com / admin)..."
  terraform login "$TERRACKUBE_API_HOST"
  TOKEN="$(jq -r --arg h "$TERRACKUBE_API_HOST" '.credentials[$h].token // empty' "$CREDS_FILE")"
fi

if [[ -z "$TOKEN" ]]; then
  log_err "No Terraform token found for ${TERRACKUBE_API_HOST} in ${CREDS_FILE}."
  exit 1
fi
log_ok "Terraform CLI token present for ${TERRACKUBE_API_HOST}."

# 3. Ensure organization 'lab' exists via Terrakube JSON:API
api_get() {
  curl -fsS -H "Authorization: Bearer ${TOKEN}" -H "Accept: application/vnd.api+json" "${TERRACKUBE_API_URL}$1"
}

api_post() {
  curl -fsS -X POST \
    -H "Authorization: Bearer ${TOKEN}" \
    -H "Content-Type: application/vnd.api+json" \
    -H "Accept: application/vnd.api+json" \
    -d "$2" \
    "${TERRACKUBE_API_URL}$1"
}

ORG_ID="$(api_get "/api/v1/organization?filter%5Borganization%5D=name==${TF_ORG}" | jq -r '.data[0].id // empty')"
if [[ -z "$ORG_ID" ]]; then
  log_info "Creating Terrakube organization '${TF_ORG}'..."
  ORG_PAYLOAD="$(jq -n --arg name "$TF_ORG" '{data:{type:"organization",attributes:{name:$name,description:"GCP Platform Lab",executionMode:"remote"}}}')"
  ORG_ID="$(api_post "/api/v1/organization" "$ORG_PAYLOAD" | jq -r '.data.id')"
  log_ok "Created organization '${TF_ORG}' (id=${ORG_ID})."
else
  log_ok "Organization '${TF_ORG}' already exists (id=${ORG_ID})."
fi

# 3b. Ensure TERRAKUBE_ADMIN team exists in org 'lab' (grants manageWorkspace/manageState/manageJob)
TEAM_ID="$(api_get "/api/v1/organization/${ORG_ID}/team?filter%5Bteam%5D=name==TERRAKUBE_ADMIN" | jq -r '.data[0].id // empty')"
if [[ -z "$TEAM_ID" ]]; then
  log_info "Creating 'TERRAKUBE_ADMIN' team in organization '${TF_ORG}'..."
  TEAM_PAYLOAD='{
    "data": {
      "type": "team",
      "attributes": {
        "name": "TERRAKUBE_ADMIN",
        "role": "admin",
        "manageWorkspace": true,
        "manageState": true,
        "manageJob": true,
        "manageModule": true,
        "manageProvider": true,
        "manageVcs": true,
        "manageTemplate": true,
        "manageCollection": true,
        "approveJob": true,
        "planJob": true
      }
    }
  }'
  TEAM_ID="$(api_post "/api/v1/organization/${ORG_ID}/team" "$TEAM_PAYLOAD" | jq -r '.data.id')"
  log_ok "Created team 'TERRAKUBE_ADMIN' (id=${TEAM_ID})."
else
  log_ok "Team 'TERRAKUBE_ADMIN' already exists in '${TF_ORG}' (id=${TEAM_ID})."
fi

# 4. Ensure workspace 'lab-dev' exists for CLI-driven remote execution (branch="remote-content")
WS_ID="$(api_get "/api/v1/organization/${ORG_ID}/workspace?filter%5Bworkspace%5D=name==${TF_WORKSPACE}" | jq -r '.data[0].id // empty')"
if [[ -z "$WS_ID" ]]; then
  log_info "Creating Terrakube CLI-driven workspace '${TF_WORKSPACE}' (remote execution)..."
  WS_PAYLOAD="$(jq -n --arg name "$TF_WORKSPACE" '{data:{type:"workspace",attributes:{name:$name,source:"empty",branch:"remote-content",terraformVersion:"1.9.8",executionMode:"remote",iacType:"terraform"}}}')"
  WS_ID="$(api_post "/api/v1/organization/${ORG_ID}/workspace" "$WS_PAYLOAD" | jq -r '.data.id')"
  log_ok "Created workspace '${TF_WORKSPACE}' (id=${WS_ID})."
else
  log_ok "Workspace '${TF_WORKSPACE}' already exists (id=${WS_ID}). Ensuring branch=remote-content..."
  WS_PATCH="$(jq -n --arg id "$WS_ID" '{data:{type:"workspace",id:$id,attributes:{source:"empty",branch:"remote-content",executionMode:"remote"}}}')"
  curl -fsS -X PATCH \
    -H "Authorization: Bearer ${TOKEN}" \
    -H "Content-Type: application/vnd.api+json" \
    -H "Accept: application/vnd.api+json" \
    -d "$WS_PATCH" \
    "${TERRACKUBE_API_URL}/api/v1/organization/${ORG_ID}/workspace/${WS_ID}" >/dev/null
fi

# 5. Upload GOOGLE_CREDENTIALS env variable to workspace (idempotent check)
if [[ ! -f "$SA_KEY_FILE" ]]; then
  log_err "Missing ${SA_KEY_FILE}. Run ./01-prereqs-and-apis.sh first."
  exit 1
fi

VAR_ID="$(api_get "/api/v1/organization/${ORG_ID}/workspace/${WS_ID}/variable" | jq -r '.data[] | select(.attributes.key=="GOOGLE_CREDENTIALS") | .id // empty')"
if [[ -z "$VAR_ID" ]]; then
  log_info "Uploading GOOGLE_CREDENTIALS to workspace '${TF_WORKSPACE}'..."
  KEY_JSON="$(jq -c . "$SA_KEY_FILE")"
  VAR_PAYLOAD="$(jq -n --arg val "$KEY_JSON" '{data:{type:"variable",attributes:{key:"GOOGLE_CREDENTIALS",value:$val,description:"GCP terrakube-runner SA key",category:"ENV",hcl:false,sensitive:true}}}')"
  api_post "/api/v1/organization/${ORG_ID}/workspace/${WS_ID}/variable" "$VAR_PAYLOAD" >/dev/null
  log_ok "Uploaded GOOGLE_CREDENTIALS as sensitive ENV variable."
else
  log_ok "GOOGLE_CREDENTIALS variable already configured on '${TF_WORKSPACE}'."
fi

# 6. Initialize Terraform against Terrakube remote backend
log_info "Running terraform init in ${REPO_ROOT}/terraform..."
terraform -chdir="${REPO_ROOT}/terraform" init -input=false
touch "$STEP03_MARKER"
log_ok "Terraform initialized against Terrakube remote backend."

step_footer \
  "terraform -chdir=${REPO_ROOT}/terraform workspace show" \
  "Using remote execution in Terrakube centralizes state locking, audit trails, and least-privilege SA credentials so developer laptops never hold production apply state locally." \
  "terraform logout ${TERRACKUBE_API_HOST} && rm -rf ${REPO_ROOT}/terraform/.terraform ${STEP03_MARKER}"
