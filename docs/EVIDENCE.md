# Evidence log (real outputs, 2026-12-18)

Everything below was run against the live environment in project `dv-s23069584-0878` (us-central1).
Public endpoint: `http://136.80.213.30`. No secret values appear in this file.

## 1. Production deploy
* CD run `50304616613`: build, push (tag = git SHA), upload bundle, deploy over IAP SSH, **smoke test** all green.
* `GET /readyz` -> `{"ready":true,"checks":{"db":true,"storage":true}}`; `GET /info` shows the deployed SHA.
* Pods: 2 x app, PostgreSQL, ClickHouse, postgres-exporter; HPA `cpu: 4%/60%` (min 2, max 6); CronJob `pg-backup` schedule `13 3 * * *` (Etc/UTC).
* Add-ons: Prometheus, Grafana, node-exporter, Loki, Grafana Alloy (all Running).

## 2. Git workflow
* `main` is protected: pull request required, six status checks required
  (`lint-and-test`, `gate-secrets-gitleaks`, `gate-dependencies-pip-audit`, `gate-password-policy`, `gate-iac-trivy-config`, `build-and-gate-image-trivy`), force-push and deletion disabled.
  Proof it works: PR #28 was refused with "the base branch policy prohibits the merge" while the check names were wrong, and merged as soon as they matched.
* One blocked PR: `fix(db)` PR #27, ci run #38, `lint-and-test` red (`ruff format`), fixed and merged after green.
* 30+ merged pull requests (see the PR list), releases v0.1.0, v0.2.0, v1.0.0 with `CHANGELOG.md`.
* Environment `prod` with a required reviewer gates `release.yml` and `rollback.yml`.

## 3. Database (least privilege, policy, backup, restore)
```
app_ro  INSERT      -> ERROR: permission denied for table items
app_rw  DROP TABLE  -> ERROR: must be owner of table items
app_rw  (DML only)  -> works through the API (INSERT/SELECT)
pgsuper ALTER ROLE app_ro PASSWORD 'short1' -> ERROR: password is too short
\du: admin | app_ro (20 connections) | app_rw (50 connections) | pgsuper (superuser, local only)
POST /api/admin/check-password {"password":"short"}            -> ok:false (min_length, upper, digit)
POST /api/admin/check-password {"password":"<strong-16-char-password>"} -> ok:true
port 5432 from the internet: closed/timeout
```
**Backup:** `manual-backup-3` -> `backup ok key=postgres/photos-20261218T141554Z.sql.gz bytes=1034`;
bucket lifecycle `Delete after age 7`; CronJob schedule `13 3 * * *`.

**Restore test**
```
1. before:  ["before-backup"]
2. DELETE FROM items (as admin)  -> DELETE 1
3. after the disaster: []
4. ops/restore.sh latest -> restore ok key=postgres/photos-20261218T141554Z.sql.gz
5. after restore: ["before-backup"]
```

## 4. Orchestration
**HPA under load (target 60%)** — 2 -> 6 replicas:
```
14:22:53 cpu: 62%/60%  pods 2
14:23:05 cpu: 323%/60% pods 6
14:24:32 cpu: 88%/60%  pods 6
14:25:03 cpu: 5%/60%   pods 6 (load stopped)
```
**Node failure drill** (`kubectl cordon` + `drain` of the server node, `/readyz` polled once per second for 150 s):
* first run (Traefik had one replica): `26 x 000`, `124 x 200`  -> ingress was a single point of failure.
* fix: Traefik with 2 replicas on different nodes + PodDisruptionBudget (PR #29).
* second run: **`150 x 200`**; app pods and both Traefik replicas rescheduled on the agent node.

**Rollback** (workflow `rollback`, run `50340210620`, environment `prod`) under continuous traffic:
version before `307ad00…` -> after `289218f…`, **125 x 200**.
First attempt showed identical versions because the version came from a ConfigMap that `rollout undo` does not revert;
fixed by moving `APP_VERSION`/`GIT_SHA` into the pod template (PR #30).

## 5. Secrets rotation
`ops/rotate-db-password.sh app_rw`: weak password `Short1` -> `REJECTED ... exit code: 3`;
strong random password -> role changed, Secret Manager version 2 created (version 1 kept), External Secrets sync forced,
deployment restarted and rolled out; `/readyz` -> ready:true; during rotation 65 x 200 and 1 x 500
(one connection in the 1-2 s window before the pods restart). Value never printed.

## 6. Monitoring and alerts
* Prometheus targets: all `up` (app x2, postgres-exporter, node-exporter x2, kubelet, apiserver, coredns, kube-state-metrics, grafana, operator).
* Custom rules loaded: `PhotoGalleryHighErrorRate` (> 3% for 1m), `PhotoGalleryHighLatencyP95` (> 400 ms for 1m),
  `PhotoGalleryDown`, `PostgresDown`, `PodRestartingOften`, `NodeDiskAlmostFull`.
* Alerts fired on purpose (PostgreSQL scaled to 0 for ~3 minutes): `PostgresDown severity=critical firing`,
  `PhotoGalleryHighErrorRate severity=critical firing`. PostgreSQL scaled back, `/readyz` ready:true.
* Dashboard `photo-gallery: RED, pods, nodes, DB` provisioned from `k8s/monitoring/dashboards/photo-gallery-red.json`.

## 7. Logging
Request traced end to end: response header `x-request-id: a354012745d54d73` ->
Loki query ``{namespace="dv-s23069584-0878"} | json | request_id="a354012745d54d73"`` returned
`{"level":"INFO","logger":"campus","msg":"request","request_id":"a354012745d54d73","method":"GET","path":"/info","status":200,"duration_ms":1.3}`.

## 8. Problems found in the real environment and how they were fixed
| # | Symptom | Cause | Fix |
|---|---|---|---|
| 1 | `terraform plan`: Cloud Resource Manager API not used | APIs not enabled on a new project | `gcloud services enable ...` (now step 1 of the runbook) |
| 2 | CD: `external-secrets.io/v1beta1` not served | operator version | manifests moved to `v1` (PR #20) |
| 3 | Trivy gate failed | busybox CVE in the ops image, real IaC findings | `apk upgrade` in the image, scoped `.trivyignore.yaml` with reasons (PR #21) |
| 4 | app CrashLoop: project not determined | GCS client without project | `GOOGLE_CLOUD_PROJECT` (PR #22) |
| 5 | app CrashLoop: `metadata.google.internal` not resolved in pods | cluster DNS | `GCE_METADATA_HOST=169.254.169.254` (PR #23) |
| 6 | `/readyz` 503 | readiness used `buckets.get`, role has objectAdmin only | check uses `objects.list` (PR #24) |
| 7 | Monitoring never installed | add-on bootstrap keyed on one CRD only | deploy checks the Prometheus CRD too (PR #25) |
| 8 | smoke test raced the rolling update | old pod still served | healthcheck waits for the expected version (PR #26) |
| 9 | pg_dump: permission denied for sequence | `app_ro` could not read sequences | grant in the migration Job, as admin (PR #28); first attempt broke startup because the app runs `create_schema` as `app_rw` |
| 10 | 26 s outage during a node drain | single Traefik replica | 2 replicas + PDB (PR #29) |
| 11 | `/info` showed a wrong version after rollback | version in ConfigMap | version in the pod template (PR #30) |
| 12 | PR could not merge although checks were green | required checks named `ci/...` | names match the job names |
