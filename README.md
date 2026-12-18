# photo-gallery — production platform (CSS4003 DevOps 2 final project)

**Owner:** Akhmetzhanov Kalzhan (s23069584) · Narxoz University, School of Digital Technologies
**Variant:** prefix `dv-s23069584-0878` · VPC `10.164.0.0/16` · PostgreSQL + ClickHouse · k3s 2 nodes · Loki + Alloy
(all values: [`variant.yaml`](variant.yaml), applied-where table: [`docs/REPORT.md`](docs/REPORT.md#0-my-variant))

A small photo-gallery web service (FastAPI, `/api/photos`) and everything needed to run it in
production on **Google Cloud**: VPC, a 2-node k3s cluster, a self-hosted PostgreSQL with least-privilege
roles and scheduled backups, ClickHouse analytics, secrets in Secret Manager, security gates,
Prometheus/Grafana monitoring, Loki logging, GitHub Actions CI/CD and Terraform.

Demo video: _TODO link_ · Live URL: _TODO (destroyed after grading)_

## Architecture

```mermaid
flowchart LR
  user([Internet user]) -- "80/443 only" --> ip[Static external IP]
  subgraph vpc["VPC 10.164.0.0/16"]
    subgraph pub["public subnet 10.164.1.0/24"]
      srv["k3s server VM<br/>Traefik ingress · app pods"]
    end
    subgraph priv["private subnet 10.164.11.0/24 (no external IP)"]
      agent["k3s agent VM<br/>PostgreSQL · ClickHouse<br/>Prometheus · Loki · app pods"]
    end
    nat[Cloud NAT]
  end
  ip --> srv
  srv <-- "cluster traffic (firewall: tag to tag)" --> agent
  agent --> nat --> inet((internet: pulls only))
  gh[GitHub Actions] -- "Workload Identity Federation, no keys" --> gcp[(Google Cloud)]
  gcp --> ar[Artifact Registry: app + ops images]
  gcp --> sm[Secret Manager]
  gcp --> gcs[(Cloud Storage: photos, backups 7d, artifacts)]
  gh -- "IAP-tunnelled SSH, OS Login (no public SSH)" --> srv
  sm -- "External Secrets via the VM service account" --> srv
  agent -- "pg_dump 03:13 UTC" --> gcs
```

* **Public vs private:** only the k3s server (Traefik on :80/:443) is reachable from the internet.
  PostgreSQL and ClickHouse run as headless `ClusterIP` services pinned to the agent node, which has
  **no external IP**. Port 22 is open only to Google's IAP range; shell access is
  `gcloud compute ssh --tunnel-through-iap`.
* **No cloud keys anywhere:** the VMs use an attached service account (metadata server); External
  Secrets, the backup job and the app (Cloud Storage) reach Google APIs through it; CI uses
  Workload Identity Federation (GitHub OIDC).
* Decisions: [`docs/adr/`](docs/adr).

## Repository map

| Path | What |
|---|---|
| `app/`, `tests/`, `Dockerfile`, `compose.yaml` | the service (template) + variant changes (`/api/photos`, symbol-optional policy) |
| `terraform/` | VPC, subnets, Cloud NAT, firewall, 2 VMs + k3s bootstrap, Artifact Registry, Cloud Storage (+lifecycle), Secret Manager, service accounts, Workload Identity Federation |
| `k8s/00-bootstrap … 40-backup` | namespace, secret store + ExternalSecrets, PostgreSQL, ClickHouse, migration Job, app, HPA, backup CronJob |
| `k8s/monitoring/`, `k8s/logging/` | Prometheus rules (3% / 400 ms), ServiceMonitors, Grafana dashboard JSON, Loki + Alloy |
| `ops/` | `backup.sh`, `restore.sh`, `healthcheck.sh`, `deploy.sh`, `rollback.sh`, `seed-secrets.sh`, `rotate-db-password.sh` |
| `.github/workflows/` | `ci.yml` (PR gates), `cd.yml` (main → Artifact Registry → cluster), `release.yml` (tag → prod with approval), `rollback.yml` |

## Deploy from zero

Prerequisites: a GCP project with billing (free trial credit is enough), `gcloud` logged in
(`gcloud auth login` and `gcloud auth application-default login`), Terraform ≥ 1.6, a budget alert.

```bash
# 1. infrastructure (network, VMs, k3s, registry, buckets, secret containers, IAM/WIF)
cd terraform && cp terraform.tfvars.example terraform.tfvars   # set project_id, github_repo
gcloud services enable cloudresourcemanager.googleapis.com serviceusage.googleapis.com iam.googleapis.com compute.googleapis.com --project dv-s23069584-0878
terraform init && terraform apply
terraform output github_variables                  # values for the GitHub repository variables

# 2. secrets: generated and stored only in Secret Manager (policy: min 16, upper+lower+digit)
GCP_PROJECT_ID=<project> ../ops/seed-secrets.sh

# 3. GitHub: repository VARIABLES from step 1; Environment "prod" with required reviewers;
#    branch protection on main (see docs/RUNBOOK.md)

# 4. first deployment (installs External Secrets, Prometheus/Grafana, Loki, Alloy, then the app):
#    merge to main: cd.yml builds, pushes and deploys; the first run also installs the add-ons
curl http://$(terraform output -raw server_public_ip)/info
```

Tear down at the end: `terraform destroy` (it also removes Cloud NAT and the static IP).

## Roll back

* Fast: Actions → **rollback** → Run workflow with an empty tag (`kubectl rollout undo`).
* To a known release: same workflow with `tag = v1.0.0` (or a SHA still in Artifact Registry).
* On the server: `sudo bash /opt/dv/current/ops/rollback.sh [tag]`.

## Troubleshooting: the app is down

```bash
gcloud compute ssh dv-s23069584-0878-server --zone <zone> --tunnel-through-iap   # no public SSH
sudo -i; export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
kubectl get nodes -o wide                                     # both Ready?
kubectl -n dv-s23069584-0878 get pods -o wide                 # who is not Ready / CrashLoop?
kubectl -n dv-s23069584-0878 describe pod <pod> | tail -30    # events: image pull, probes, scheduling
kubectl -n dv-s23069584-0878 logs deploy/dv-s23069584-0878-app --tail=50   # JSON logs, find request_id
kubectl -n dv-s23069584-0878 get externalsecret               # SecretSynced? (if not: service account / IAM)
ss -tlnp | grep -E ':80|:443|:6443'                           # ports listening on the server
curl -s localhost/readyz                                       # DB/storage check from the node
journalctl -u k3s -n 100 --no-pager                            # k3s server (journalctl -u k3s-agent on the agent)
tail -n 50 /var/log/dv-bootstrap.log                           # VM bootstrap output
ops/healthcheck.sh http://<server_public_ip>                  # from anywhere
```

Typical causes: registry pull secret expired (`kubectl -n … create job --from=cronjob/…-registry-refresh manual-refresh`),
secrets not seeded yet (`ops/seed-secrets.sh`), DB pod pending because the agent node is down.

## Local development

```bash
cp .env.example .env && docker compose up --build        # app + PostgreSQL on :8000
make venv && make test && make lint
```

## Dashboards and observability

Grafana: `kubectl -n monitoring port-forward svc/dv-s23069584-0878-prom-grafana 3000:80`
(dashboard **photo-gallery: RED, pods, nodes, DB**, JSON in
[`k8s/monitoring/dashboards`](k8s/monitoring/dashboards)). Follow one request in Loki:
`{namespace="dv-s23069584-0878"} | json | request_id="<id>"`.
