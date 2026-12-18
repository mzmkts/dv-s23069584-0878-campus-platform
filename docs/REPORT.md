# CSS4003 Final Project Report — photo-gallery

Replace every `<…>`. Every section needs evidence: screenshot, command output (text) or a link to a file,
commit, PR or pipeline run. Export this file to PDF and submit it with the repository link.

| | |
|---|---|
| Student | Akhmetzhanov Kalzhan, <student ID> |
| Repository | https://github.com/<user>/dv-s23069584-0878-campus-platform |
| Final commit / tag | `<final → commit SHA>` (tag `final`) |
| Track | GCP (own account, free trial) |
| Demo video | <link> |
| Live URL (if still running) | http://<ip> |

## 0. My variant

| Field | My value | Where it is applied (file / screenshot) |
|---|---|---|
| theme | Photo gallery | `APP_NAME=photo-gallery` in `k8s/30-app/app.yaml`; `/api/photos` in `app/main.py`; README title |
| resource_prefix | dv-s23069584-0878 | every name in `terraform/*.tf` (e.g. `google_compute_network.main` → `dv-s23069584-0878-vpc`), `k8s/**` (namespace, Deployment, StatefulSets) <screenshot: `kubectl get all -A`, Artifact Registry and bucket names> |
| vpc_cidr | 10.164.0.0/16 | `terraform/variables.tf` `vpc_cidr`, `network.tf` <screenshot: VPC console> |
| db_engine | postgresql | `k8s/10-data/postgres.yaml` (self-hosted StatefulSet `postgres:17.6`) |
| clickhouse_required | yes | `k8s/10-data/clickhouse.yaml`, app `CLICKHOUSE_URL_FILE`; query in section 7 |
| cluster | k3s-2-nodes | `terraform/compute.tf` (server + agent), `kubectl get nodes -o wide` in section 6 |
| logging_stack | loki-alloy | `k8s/logging/loki.yaml`, `k8s/logging/values-alloy.yaml` |
| password_min_length | 16 | `k8s/10-data/postgres.yaml` (init script `MIN_LEN=16`), `PASSWORD_MIN_LENGTH` in `k8s/30-app/app.yaml`, `scripts/check_password_policy.py`, `ops/seed-secrets.sh` |
| password_require_symbol | no | `PASSWORD_REQUIRE_SYMBOL=false` (`k8s/30-app/app.yaml`, `app/security.py`), no symbol rule in DB init script / CI gate |
| hpa_cpu_target | 60 % | `k8s/30-app/app.yaml` HPA `averageUtilization: 60` |
| alert_error_rate_pct | 3 | `k8s/monitoring/alert-rules.yaml` `PhotoGalleryHighErrorRate` (`> 3`) |
| alert_p95_ms | 400 | `k8s/monitoring/alert-rules.yaml` `PhotoGalleryHighLatencyP95` (`> 400`) |
| backup_cron_utc | `13 3 * * *` | `k8s/40-backup/backup-cronjob.yaml` `schedule` + `timeZone: Etc/UTC` |
| backup_retention_days | 7 | `terraform/storage.tf` lifecycle rule `age = 7` (action Delete) <screenshot: bucket lifecycle> |

## 1. Architecture

<diagram: copy the Mermaid diagram from README.md or export it as an image>

The internet reaches only the k3s server (static external IP, ports 80/443, Traefik ingress) in the public subnet.
The agent VM (private subnet, no inbound from the internet) runs PostgreSQL, ClickHouse, Prometheus and Loki;
app replicas run on both nodes. Images are in Artifact Registry, secrets in Secret Manager (synced by External Secrets with
the VM service account), photos and backups in Cloud Storage. CI uses Workload Identity Federation and deploys through IAP SSH.

## 2. Linux operations

* Scripts: `ops/backup.sh`, `ops/restore.sh`, `ops/healthcheck.sh` (all `set -euo pipefail`, usage text, non-zero exit codes)
* Schedule (`13 3 * * *`): `k8s/40-backup/backup-cronjob.yaml` + <`kubectl get cronjob` and recent `kubectl get jobs`>
* VM bootstrap: `terraform/user_data/server.sh.tftpl`, `agent.sh.tftpl` (cloud-init) + <`/var/log/dv-bootstrap.log` excerpt>
* Evidence: <`ops/backup.sh` without arguments printing usage + exit code; `healthcheck.sh` output>
* Troubleshooting commands: README → "Troubleshooting: the app is down"

## 3. Git workflow

* Branch protection: <screenshot>
* PRs: <link to closed PRs, count ≥ 8>
* Releases: <links to ≥ 3 Releases> + `CHANGELOG.md`
* gitleaks on full history: <output of the `gate-secrets-gitleaks` job>

## 4. Cloud & network

* VPC / subnets with `vpc_cidr`: <`terraform output`: vpc 10.164.0.0/16, public 10.164.1.0/24, private 10.164.11.0/24>

| Rule | Source | Port | Why |
|---|---|---|---|
| allow-web (tag dv-edge) | 0.0.0.0/0 | 80, 443 | public web entry (Traefik) |
| allow-iap-ssh (tag dv-node) | 35.235.240.0/20 (IAP) | 22 | SSH only through Identity-Aware Proxy, no public SSH |
| allow-nodes (tag dv-node) | tag dv-node | all | k3s API, flannel, kubelet between the two nodes only |
| default | — | — | everything else is denied (GCP implied deny ingress); agent has no external IP; egress via Cloud NAT |

* DB not public: <failed `nc -vz <ip> 5432` and `nc -vz <agent_private_ip> 5432` from my laptop>
* No keys on VMs: <metadata-server query on a node showing the service account; no key files in `~/.config/gcloud`; pod env without keys>

## 5. Docker & registry

* Dockerfile: `Dockerfile` (multi-stage, user `app` uid 10001); final image size: <…>; runs as: <`id` output from CI>
* Registry: <`gcloud artifacts docker images list` with SHA and semver tags; repository has immutable tags>
* compose: <`docker compose up` still works>

## 6. Orchestration (cluster)

* Cluster (k3s-2-nodes): <`kubectl get nodes -o wide`>
* Manifests: `k8s/`
* `kubectl get deploy,svc,ingress,hpa,pvc -A`: <output>
* Probes and limits: <describe output>
* HPA at 60 % scaling under load: <before/after `kubectl get hpa`>
* Node failure drill: <cordon/drain output, pods rescheduled, curl 200 throughout>
* Rolling update with zero errors + rollback: <commands + load-tool output + rollback run>

## 7. Database: roles, policy, backups

* Engine/version: PostgreSQL 17.6, self-hosted StatefulSet on the private agent node
* Roles and grants: `k8s/10-data/postgres.yaml` + <app_ro INSERT denied, app_rw DROP TABLE denied>
* Password policy in DB (min 16, no symbol required): init script rejects violations at bootstrap, `passwordcheck` module loaded, `ops/rotate-db-password.sh` gate + <a rejected weak password>
* Policy via `/api/admin/check-password`: <curl weak/strong>
* Backups in object storage: <`gcloud storage ls gs://dv-s23069584-0878-backups/postgres/`>; retention 7 days: <lifecycle rule>
* Restore test: <steps + before/after query output>
* ClickHouse: <`SELECT action, count() FROM campus.events GROUP BY action` output>

## 8. Secret management

* Where secrets live: <Secret Manager screenshot, values hidden>
* How they reach pods: External Secrets Operator (`k8s/00-bootstrap/external-secrets.yaml`), files via `*_FILE`
* Rotation: <`rotate-db-password.sh app_rw` output + `/readyz` 200 after>
* Proof nothing is in git/images: <gitleaks + `docker history`>

## 9. Security checks (CI gates)

| Gate | Tool | Workflow file | Blocking? |
|---|---|---|---|
| Secrets | gitleaks (full history) | `.github/workflows/ci.yml` job `gitleaks` | yes (required check) |
| Image | Trivy (HIGH, CRITICAL) | `ci.yml` job `image` | yes |
| Dependencies | pip-audit | `ci.yml` job `pip-audit` | yes |
| IaC | trivy config (Terraform + k8s) | `ci.yml` job `iac-scan` | yes |
| Password policy | `scripts/check_password_policy.py` | `ci.yml` job `password-policy` | yes |

* A PR blocked by a gate and its fix: <links>
* Accepted exceptions: see `.trivyignore.yaml` (each entry has a path scope and a reason)

## 10. Monitoring

* Prometheus targets up: <screenshot>
* Grafana dashboard (JSON in repo): `k8s/monitoring/dashboards/photo-gallery-red.json` + <screenshot>
* Alert rules: `PhotoGalleryHighErrorRate` (> 3 %), `PhotoGalleryHighLatencyP95` (> 400 ms), `PostgresDown`, `PodRestartingOften`, `NodeDiskAlmostFull`
* An alert fired on purpose: <how + screenshot>

## 11. Logging

* Stack: Loki + Grafana Alloy, retention 168 h (ADR 0003)
* Query tracing one `request_id`: <LogQL + result>

## 12. CI/CD

* Workflows: `ci.yml`, `cd.yml`, `release.yml`, `rollback.yml`
* A PR run: <link>; a main deploy run: <link>; a tag release run with approval: <link + approval screenshot>
* Rollback: `rollback.yml` / `ops/rollback.sh` + <proof>
* Cloud auth from CI: Workload Identity Federation with GitHub OIDC (`terraform/iam.tf`); deploy via IAP SSH (ADR 0005)

## 13. Infrastructure as code

* Terraform layout: `terraform/` (network, compute, iam, storage, secrets, outputs)
* Clean plan after apply: <"No changes">
* Destroy + apply from zero: <outputs>
* State: local `terraform.tfstate`, git-ignored (<or remote GCS state>)

## 14. Decisions (ADRs)

| # | Decision | Alternatives considered | Why |
|---|---|---|---|
| 0001 | k3s on 2 VMs | EKS, kind, 1 node | variant; real multi-node, cheap |
| 0002 | Secret Manager + External Secrets | CI copy, SOPS, Terraform-held values | no keys, rotation, single source of truth |
| 0003 | Loki + Alloy, 7-day retention | CloudWatch + Fluent Bit, Promtail | variant; low cost |
| 0004 | pg_dump CronJob + GCS lifecycle | WAL-G, disk snapshots | simple, retention cannot be broken by a script |
| 0005 | WIF + IAP SSH deploy | service-account keys, exposed kubeconfig | no long-lived keys, no open ports |

## 15. Cost and teardown

* Monthly estimate (Pricing Calculator link): <…> (e2-medium + e2-standard-2, Cloud NAT, static IP, ~8 secrets, Cloud Storage, Artifact Registry)
* What I destroyed and when: <`terraform destroy` output + date>

## 16. Reflection

* What was hardest and how I solved it: <…>
* What I would do next with more time: <…>
