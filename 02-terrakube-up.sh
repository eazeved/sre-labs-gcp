#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"

step_banner "02 - Local Terrakube Up (*.localhost + mkcert TLS)" \
  "Clean stale platform.local / Docker state, generate mkcert TLS files before Compose, boot Terrakube, and verify /.well-known/terraform.json."

# 1. Pitfall fix: Remove stale platform.local entries from /etc/hosts
if grep -q "platform\.local" /etc/hosts 2>/dev/null; then
  log_warn "Found stale platform.local entries in /etc/hosts. Removing with sudo..."
  sudo sed -i.bak '/platform\.local/d' /etc/hosts
  log_ok "Removed stale platform.local entries from /etc/hosts."
else
  log_ok "No stale platform.local entries in /etc/hosts."
fi

# 2. Pitfall fix: Remove old Terrakube state and stale Docker network before setup
if [[ -d "${TERRACKUBE_DIR}/docker-compose" ]]; then
  log_info "Stopping any previous Terrakube Docker Compose stack and volumes..."
  docker compose -f "${TERRACKUBE_DIR}/docker-compose/docker-compose.yml" down -v --remove-orphans >/dev/null 2>&1 || true
fi

if docker network inspect terrakube-network >/dev/null 2>&1; then
  log_warn "Removing stale Docker network terrakube-network..."
  docker network rm terrakube-network >/dev/null 2>&1 || true
fi

# 3. Clone Terrakube repository if missing
if [[ ! -d "$TERRACKUBE_DIR/.git" ]]; then
  log_info "Cloning terrakube-io/terrakube into ${TERRACKUBE_DIR}..."
  git clone --depth 1 https://github.com/terrakube-io/terrakube.git "$TERRACKUBE_DIR"
else
  log_ok "Terrakube repository already present at ${TERRACKUBE_DIR}."
fi

COMPOSE_DIR="${TERRACKUBE_DIR}/docker-compose"
cd "$COMPOSE_DIR"

# 4. Pitfall fix: Delete any directories Docker may have created for missing bind-mounted cert files
CERT_FILES=(key.pem cert.pem privkey.pem fullchain.pem rootCA.pem)
for f in "${CERT_FILES[@]}"; do
  if [[ -d "$f" ]]; then
    log_warn "Removing directory '${f}' accidentally created by Docker bind-mount..."
    rm -rf "$f"
  fi
done

# 5. Generate mkcert CA & *.localhost TLS certificate BEFORE docker compose up
# Use exact filenames mounted by docker-compose.yml (./key.pem and ./cert.pem)
log_info "Installing local mkcert CA and generating *.localhost TLS certificates..."
mkcert -install >/dev/null
mkcert -key-file key.pem -cert-file cert.pem \
  localhost \
  terrakube.localhost \
  terrakube-api.localhost \
  terrakube-registry.localhost \
  terrakube-executor.localhost \
  terrakube-dex.localhost
cp "$(mkcert -CAROOT)/rootCA.pem" rootCA.pem
chmod 644 cert.pem rootCA.pem
chmod 600 key.pem
log_ok "Generated key.pem, cert.pem, and rootCA.pem."

# 6. Pin Terrakube >= 2.34.0 (required for TERRAFORM_LOGIN_ENABLED) and configure .env
TK_VER="${TERRAKUBE_VERSION:-2.34.0}"
if [[ -f .env ]]; then
  set_env_var() {
    local k="$1" v="$2"
    if grep -q "^${k}=" .env; then
      sed -i.bak "s|^${k}=.*|${k}=${v}|" .env
    else
      printf '\n%s=%s\n' "$k" "$v" >> .env
    fi
  }
  set_env_var "TK_VERSION" "$TK_VER"
  set_env_var "DOMAIN" "localhost"
  set_env_var "TERRAFORM_LOGIN_ENABLED" "true"
  set_env_var "TK_REDIS_CONTAINER_NAME" "redis-service"
  set_env_var "TK_OUTPUT_ENDPOINT" "http://minio:9000"
  rm -f .env.bak
fi
if [[ -f config-ldap.yaml ]]; then
  sed -i.bak 's|# - "https://terrakube-api.localhost/oauth/callback"|- "https://terrakube-api.localhost/oauth/callback"|' config-ldap.yaml
  rm -f config-ldap.yaml.bak
fi
log_ok "Configured .env (TK_VERSION=${TK_VER}, TERRAFORM_LOGIN_ENABLED=true) and Dex OAuth callback."

# 7. Start Terrakube
log_info "Pulling Terrakube ${TK_VER} images and starting via Docker Compose..."
docker compose up -d --force-recreate

# 8. Wait for https://terrakube-api.localhost/.well-known/terraform.json to return valid JSON
log_info "Waiting for ${TERRACKUBE_API_URL}/.well-known/terraform.json to return JSON..."
for i in $(seq 1 45); do
  if check_terrakube_discovery; then
    log_ok "Terrakube discovery endpoint is live and returning JSON."
    curl -fsS "${TERRACKUBE_API_URL}/.well-known/terraform.json" | jq .
    break
  fi
  if [[ "$i" -eq 45 ]]; then
    log_err "Timed out waiting for ${TERRACKUBE_API_URL}/.well-known/terraform.json"
    docker compose ps
    docker compose logs --tail 60 terrakube-api
    exit 1
  fi
  sleep 4
done

step_footer \
  "curl -fsS https://terrakube-api.localhost/.well-known/terraform.json | jq ." \
  "Docker silently creates host directories when bind-mounted files are missing, breaking TLS startup; pre-generating mkcert certs and using *.localhost avoids /etc/hosts drift." \
  "docker compose -f ${COMPOSE_DIR}/docker-compose.yml down -v"
