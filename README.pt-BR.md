# Lab de Platform Engineering & SRE em GCP (`gcp-sre-lab-eazevedo`)

[English](README.md) | [Português (BR)](README.pt-BR.md)

> **Projeto:** `gcp-sre-lab-eazevedo` | **Região:** `us-central1` | **Owner:** `eazevedo` | **IaC:** Terrakube Remoto + Terraform | **IA:** Vertex AI Gemini + Google Search Grounding

Laboratório prático de **Platform Engineering & SRE** para **macOS**, combinando um plano de controle **Terrakube** local com execução remota (`*.localhost` + TLS via `mkcert`) e infraestrutura na **Google Cloud Platform**, com **GKE Autopilot**, **ArgoCD**, **Kyverno**, **Prometheus**, **Cloud Monitoring (SLOs + Alertas)**, **Backstage** e um **SRE Copilot com Gemini na Vertex AI**.

## Arquitetura

```mermaid
flowchart LR
  subgraph MAC["Estação macOS (Local)"]
    CLI["Terraform CLI + Scripts 01-07"]
    TK["Terrakube Stack (Docker Compose + mkcert *.localhost)"]
    CLI -->|"terraform login / plan / apply"| TK
  end

  subgraph GCP["Projeto GCP: gcp-sre-lab-eazevedo (us-central1, owner=eazevedo)"]
    AR["Artifact Registry (platform-lab)"]
    CB["Cloud Build"]
    GKE["GKE Autopilot (lab-autopilot)"]
    CR["Cloud Run: sre-copilot (512Mi, cpu_idle=true)"]
    CM["Cloud Monitoring (SLO 99% + Alerta 5xx)"]
    VAI["Vertex AI Gemini + Google Search Grounding"]

    CB -->|"Push da imagem"| AR
    AR -->|"Deploy"| CR
    CR -->|"Leitura K8s / PromQL"| GKE
    CR -->|"Raciocínio com grounding"| VAI
    CR -->|"Telemetria"| CM
  end

  subgraph K8S["Dentro do GKE Autopilot"]
    ARGO["ArgoCD (GitOps)"]
    KYV["Kyverno (Políticas Pod Security)"]
    PROM["kube-prometheus-stack"]
    BS["Backstage Catalog ConfigMap"]
  end

  TK -->|"GOOGLE_CREDENTIALS (SA terrakube-runner)"| GCP
  GKE --- K8S
```

## Decisões de Arquitetura e Controle de Custo

| Decisão | Escolha | Motivo |
| --- | --- | --- |
| **Região** | `us-central1` | Menor faixa de preço nos EUA para GKE Autopilot, Cloud Run e Artifact Registry, com elegibilidade ao Free Tier e suporte completo à Vertex AI |
| **Compute** | GKE Autopilot + Cloud Run (`cpu_idle = true`) | Cobrança por vCPU/RAM de pods agendados no GKE; escala para zero no Cloud Run com `512Mi` de memória |
| **Governança** | Labels `owner = "eazevedo"` | Aplicado em todo o Terraform via `default_labels`, `resource_labels` (GKE) e `user_labels` (Monitoring) |
| **Orçamento** | Alerta de \$50 mensais | Escopo restrito a `projects/gcp-sre-lab-eazevedo` com gatilhos em 50%, 90% e 100% (previsto) |
| **IA** | Vertex AI Gemini (`gemini-2.5-flash`) | Padrão *wrapper agent* combinando ferramentas somente-leitura (GKE/Prometheus) com Google Search grounding |

## Pré-requisitos (macOS)

- **Projeto GCP & Billing:** `gcp-sre-lab-eazevedo` vinculado a uma conta de faturamento ativa.
- **Ferramentas CLI:** `gcloud`, `terraform`, `docker` (Docker Desktop ou OrbStack com >= 4 GB de RAM), `kubectl`, `helm`, `mkcert`, `jq`, `curl`, `git`.

```bash
brew install terraform kubectl helm mkcert jq git
```

## Início Rápido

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

## Roteiro dos Scripts

Todos os scripts são **idempotentes** e exibem **Goal**, **Verify**, **Key Takeaway** e **Cleanup**.

| Script | Escopo | O que executa |
| --- | --- | --- |
| `01-prereqs-and-apis.sh` | macOS + IAM e APIs GCP | Valida ferramentas locais, habilita APIs (GKE, AR, Cloud Build, Run, Monitoring, Vertex AI), cria a identidade de serviço `monitoring.googleapis.com`, cria a SA `terrakube-runner` e gera `.secrets/terrakube-runner-key.json` |
| `02-terrakube-up.sh` | Terrakube Local | Limpa entradas antigas `platform.local` e redes Docker, remove diretórios criados por bind-mount (`key.pem`/`cert.pem`), gera certificados `mkcert` `*.localhost`, fixa Terrakube `2.34.0`, habilita `TERRAFORM_LOGIN_ENABLED=true` e callback OAuth no Dex, e valida `/.well-known/terraform.json` |
| `03-terrakube-config-and-login.sh` | Config Terrakube & Init | Executa `terraform login`, cria a org `lab`, o time `TERRAKUBE_ADMIN` e o workspace `lab-dev` (`branch="remote-content"`), envia `GOOGLE_CREDENTIALS` e roda `terraform init` |
| `04-terraform-plan-apply.sh` | Plan & Apply Remoto | Garante que o script 03 foi concluído e executa `terraform plan` e `apply` remotamente no Terrakube para provisionar GKE Autopilot, Artifact Registry, Cloud Run e SLOs no Cloud Monitoring |
| `05-gke-and-gitops.sh` | GKE + GitOps + Políticas | Configura o `kubectl`, instala ArgoCD e Kyverno via Helm e aplica `k8s/kyverno/require-labels-and-nonroot.yaml` (Audit) e `k8s/argocd/sample-app.yaml` (`podinfo`) |
| `06-observability.sh` | Métricas e SLOs | Instala `kube-prometheus-stack` enxuto, valida `/api/v1/targets` no Prometheus e lista SLOs (99% via `request_based_sli`) e políticas de alerta no Cloud Monitoring |
| `07-cloudrun-backstage-and-copilot.sh` | Build, Portal e IA | Compila a imagem `sre-copilot` via Cloud Build, atualiza o Cloud Run via Terraform, aplica o catálogo Backstage no GKE e testa `/healthz` e `/ask` com grounding |
| `99-teardown.sh` | Limpeza Completa | Remove releases Helm e namespaces antes, executa `terraform destroy`, encerra o Terrakube local e confirma que não restaram recursos pagos no GCP |

## Armadilhas Resolvidas no Código

1. **Diretórios acidentais em bind-mount do Docker:** O script `02` apaga eventuais diretórios `key.pem`, `cert.pem` e `rootCA.pem` e gera os arquivos TLS exatos esperados pelo `docker-compose.yml` antes do `docker compose up`.
2. **OAuth broker no Terrakube `2.34.0` e callback do Dex:** Fixa `TK_VERSION=2.34.0`, ativa `TERRAFORM_LOGIN_ENABLED=true`, descomenta `https://terrakube-api.localhost/oauth/callback` no `config-ldap.yaml` e corrige os hostnames internos `redis-service` e `minio`.
3. **RBAC no Terrakube e modo CLI-driven:** Cria o time `TERRAKUBE_ADMIN` na org `lab` (evitando erro `403` ao criar workspaces) e define `branch="remote-content"` para o JGit não tentar clonar `source="empty"`.
4. **Identidade do Cloud Monitoring e SLO customizado:** Inicializa `monitoring.googleapis.com` no script `01` e utiliza `request_based_sli` (`good_total_ratio`) em vez de `basic_sli` no `google_monitoring_custom_service`.
5. **Restrição de CPU/Memória no Cloud Run:** Define `memory = "512Mi"` com `cpu_idle = true` para permitir escala a zero com menor custo.

## SRE Copilot (`copilot/`)

O serviço FastAPI `sre-copilot` implementa um padrão de **wrapper agent**:
- **Ferramentas GKE (somente leitura):** `list_unhealthy_pods` e `get_recent_events`.
- **Ferramenta Prometheus (somente leitura):** `query_prometheus` (consultas instantâneas PromQL via `HTTP GET`).
- **Vertex AI Gemini + Google Search Grounding:** Cruza a telemetria real do cluster com documentação pública atualizada de Kubernetes/GCP e retorna citações verificáveis.

## Teardown (Evitar Custos)

Ao terminar os testes, remova toda a infraestrutura para evitar cobranças contínuas de GKE Autopilot e Cloud Monitoring:

```bash
CONFIRM_DESTROY=yes ./99-teardown.sh
```
