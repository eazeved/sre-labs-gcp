# GCP Platform Engineering & SRE Lab (`gcp-sre-lab-eazevedo`)

[English](README.md) | [Português (BR)](README.pt-BR.md)

> **Project:** `gcp-sre-lab-eazevedo` | **Region:** `us-central1` | **Owner:** `eazevedo` | **IaC:** Terrakube Remote + Terraform | **AI:** Vertex AI Gemini + Google Search Grounding

A hands-on, cost-conscious **Platform Engineering & SRE lab** for **macOS**, pairing a local **Terrakube** remote execution control plane (`*.localhost` + `mkcert` TLS) with **Google Cloud Platform**, **GKE Autopilot**, **ArgoCD**, **Kyverno**, **Prometheus**, **Cloud Monitoring SLOs**, **Backstage**, and a **Vertex AI Gemini SRE Copilot**.

## Architecture

```mermaid
flowchart LR
  subgraph MAC["macOS Workstation (Local)"]
    CLI["Terraform CLI + Scripts 01-07"]
    TK["Terrakube Stack (Docker Compose + mkcert *.localhost)"]
    CLI -->|"terraform login / plan / apply"| TK
  end

  subgraph GCP["GCP Project: gcp-sre-lab-eazevedo (us-central1, owner=eazevedo)"]
    AR["Artifact Registry (platform-lab)"]
    CB["Cloud Build"]
    GKE["GKE Autopilot (lab-autopilot)"]
    CR["Cloud Run: sre-copilot (512Mi, cpu_idle=true)"]
    CM["Cloud Monitoring (99% SLO + 5xx Alert)"]
    VAI["Vertex AI Gemini + Google Search Grounding"]

    CB -->|"Push image"| AR
    AR -->|"Deploy"| CR
    CR -->|"Read-only K8s / PromQL"| GKE
    CR -->|"Grounded reasoning"| VAI
    CR -->|"Telemetry"| CM
  end

  subgraph K8S["Inside GKE Autopilot"]
    ARGO["ArgoCD (GitOps)"]
    KYV["Kyverno (Pod Security Policies)"]
    PROM["kube-prometheus-stack"]
    BS["Backstage Catalog ConfigMap"]
  end

  TK -->|"GOOGLE_CREDENTIALS (terrakube-runner SA)"| GCP
  GKE --- K8S
```

## Design & Cost Guardrails

| Decision | Choice | Why |
| --- | --- | --- |
| **Region** | `us-central1` | Lowest US pricing tier for GKE Autopilot, Cloud Run, and Artifact Registry, with Free Tier and Vertex AI support |
| **Compute** | GKE Autopilot + Cloud Run (`cpu_idle = true`) | Pay only for scheduled pod vCPU/RAM on GKE; scale-to-zero on Cloud Run with `512Mi` memory |
| **Governance** | `owner = "eazevedo"` labels | Applied across Terraform via `default_labels`, `resource_labels` (GKE), and `user_labels` (Monitoring) |
| **Budget** | \$50 monthly budget alert | Scoped to `projects/gcp-sre-lab-eazevedo` with 50%, 90%, and 100% (forecasted) thresholds |
| **AI Stack** | Vertex AI Gemini (`gemini-2.5-flash`) | Wrapper-agent pattern combining read-only GKE/Prometheus tools with Google Search grounding |

## Prerequisites (macOS)

- **GCP Project & Billing:** `gcp-sre-lab-eazevedo` with an active billing account.
- **CLI Tools:** `gcloud`, `terraform`, `docker` (Docker Desktop or OrbStack with >= 4 GB RAM), `kubectl`, `helm`, `mkcert`, `jq`, `curl`, `git`.

```bash
brew install terraform kubectl helm mkcert jq git
```

## Quickstart

```bash
chmod +x *.sh lib/*.sh
./01-prereqs-and-apis.sh
./02-terrakube-up.sh
./03-terrakube-config-and-login.sh
./04-terraform-plan-apply.sh
./05-gke-and-gitops.sh
./06-observability.sh
./07-cloudrun-backstage-and-copilot.sh
```

## Lab Steps

Every script is **idempotent** and prints its **Goal**, **Verify** command, **Key Takeaway**, and **Cleanup** command.

| Script | Scope | Key Actions |
| --- | --- | --- |
| `01-prereqs-and-apis.sh` | macOS + GCP IAM & APIs | Validates tools, enables GKE/AR/Cloud Build/Run/Monitoring/Vertex AI APIs, initializes `monitoring.googleapis.com` service identity, creates `terrakube-runner` SA + `.secrets/terrakube-runner-key.json` |
| `02-terrakube-up.sh` | Local Terrakube | Cleans stale `platform.local` hosts & Docker networks, removes any directory-trapped `key.pem`/`cert.pem`, generates `mkcert` `*.localhost` certs, pins Terrakube `2.34.0`, enables `TERRAFORM_LOGIN_ENABLED=true` & Dex OAuth callback, verifies `/.well-known/terraform.json` |
| `03-terrakube-config-and-login.sh` | Terrakube Org & Init | Authenticates CLI (`terraform login`), creates org `lab`, `TERRAKUBE_ADMIN` team, and CLI-driven workspace `lab-dev` (`branch="remote-content"`), uploads `GOOGLE_CREDENTIALS`, runs `terraform init` |
| `04-terraform-plan-apply.sh` | Remote IaC Apply | Enforces script 03 completion, executes remote `terraform plan` & `apply` inside Terrakube for GKE Autopilot, Artifact Registry, Cloud Run, and Cloud Monitoring SLOs |
| `05-gke-and-gitops.sh` | GKE + GitOps + Policy | Connects `kubectl`, installs ArgoCD & Kyverno via Helm, applies `k8s/kyverno/require-labels-and-nonroot.yaml` (Audit) and `k8s/argocd/sample-app.yaml` (`podinfo`) |
| `06-observability.sh` | Metrics & SLOs | Installs lightweight `kube-prometheus-stack`, checks `/api/v1/targets`, verifies Cloud Monitoring 99% `request_based_sli` SLO and 5xx alert policy |
| `07-cloudrun-backstage-and-copilot.sh` | Build, Portal & AI | Builds `sre-copilot` via Cloud Build, updates Cloud Run via Terraform, registers Backstage catalog ConfigMap, tests `/healthz` and grounded `/ask` |
| `99-teardown.sh` | Full Cleanup | Uninstalls Helm releases & namespaces first, runs `terraform destroy`, stops local Terrakube Compose, verifies zero billable GKE/Cloud Run resources remain |

## Pitfalls Handled in This Lab

1. **Docker bind-mount directory trap:** `02-terrakube-up.sh` deletes any host directories named `key.pem`, `cert.pem`, or `rootCA.pem` and generates the exact TLS files expected by `docker-compose.yml` before `docker compose up`.
2. **Terrakube `2.34.0` OAuth broker & Dex callback:** Pins `TK_VERSION=2.34.0`, enables `TERRAFORM_LOGIN_ENABLED=true`, uncomments `https://terrakube-api.localhost/oauth/callback` in `config-ldap.yaml`, and fixes internal `redis-service` / `minio` hostnames.
3. **Terrakube RBAC & CLI-driven workspace mode:** Creates the `TERRAKUBE_ADMIN` team inside org `lab` (preventing `403` on workspace creation) and sets `branch="remote-content"` so JGit doesn't try to clone `source="empty"`.
4. **Cloud Monitoring service identity & custom SLOs:** Pre-creates the `monitoring.googleapis.com` identity in script `01` and uses `request_based_sli` (`good_total_ratio`) instead of `basic_sli` for `google_monitoring_custom_service`.
5. **Cloud Run memory/CPU constraint:** Sets `memory = "512Mi"` with `cpu_idle = true` for cost-safe scale-to-zero.

## SRE Copilot (`copilot/`)

The `sre-copilot` FastAPI service uses a **wrapper-agent** pattern:
- **Read-only GKE tools:** `list_unhealthy_pods` and `get_recent_events` (non-mutating cluster inspection).
- **Read-only Prometheus tool:** `query_prometheus` (PromQL instant queries via `HTTP GET`).
- **Vertex AI Gemini + Google Search Grounding:** Synthesizes live cluster telemetry with up-to-date public Kubernetes/GCP troubleshooting guidance and returns source citations.

## Teardown

Always tear down when finished to avoid ongoing GKE Autopilot control-plane/pod and Cloud Monitoring charges:

```bash
CONFIRM_DESTROY=yes ./99-teardown.sh
```
