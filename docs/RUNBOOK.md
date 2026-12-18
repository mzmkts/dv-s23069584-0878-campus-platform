# Runbook: build it, prove it, tear it down (Google Cloud)

Do the steps in order. After each one run the **Evidence** commands and save a screenshot or the
text output: the report is graded only on evidence ("no evidence = no points").
Replace `<ip>` with `terraform output -raw server_public_ip`. Shortcuts used below:

```bash
export P=<project-id> Z=us-central1-a
alias srv='gcloud compute ssh dv-s23069584-0878-server --zone $Z --project $P --tunnel-through-iap'
```

## 0. Before anything
* Create the GCP project, link billing (free trial), create a **budget + alert** (screenshot). One region everywhere.
* `gcloud auth login && gcloud auth application-default login && gcloud config set project $P`
* `gh repo create dv-s23069584-0878-campus-platform --public --template weeebdev-edu/css4003-final-project`
* GitHub → Settings → Branches: protect `main` (require PR, require the six status checks, named exactly like the jobs: `lint-and-test`, `gate-*`, `build-and-gate-image-trivy`; block force pushes). Screenshot.
* GitHub → Settings → Environments → `prod`: add yourself as required reviewer. Screenshot.

## 1. Infrastructure (Terraform)
```bash
# a new project has the APIs off: enable them first (otherwise terraform plan fails)
gcloud services enable cloudresourcemanager.googleapis.com serviceusage.googleapis.com iam.googleapis.com compute.googleapis.com --project dv-s23069584-0878
cd terraform && terraform init && terraform apply
terraform output
```
Evidence: `terraform output`, `terraform plan` ("No changes"), VPC page (subnets 10.164.1.0/24 and 10.164.11.0/24),
firewall rules table (80/443 to the edge tag, 22 only from 35.235.240.0/20),
`gcloud compute instances list` (the agent has no EXTERNAL_IP).
Wait ~4 minutes, then check the bootstrap: `srv` → `sudo kubectl get nodes -o wide` (both Ready).

**Evidence – no keys on VMs:** on a node: `curl -s -H 'Metadata-Flavor: Google' http://169.254.169.254/computeMetadata/v1/instance/service-accounts/default/email`
(the service account), `ls ~/.config/gcloud /root/.config/gcloud` (no key files); in a pod:
`kubectl exec ... -- env | grep -iE 'google|aws|key'` (nothing).

## 2. Secrets
```bash
GCP_PROJECT_ID=$P ./ops/seed-secrets.sh          # values exist only in Secret Manager
```
Evidence: Secret Manager console (values hidden, versions), later `kubectl -n dv-s23069584-0878 get externalsecret` (SecretSynced).

## 3. First deploy
Create the GitHub **variables** from `terraform output github_variables`
(GCP_PROJECT_ID, GCP_REGION, GCP_ZONE, SERVER_NAME, SERVER_IP, GCP_WIF_PROVIDER, GCP_CI_SA).
Make sure step 2 (secrets) is done, then push a commit to `main`: the `cd` run builds, pushes, uploads the
bundle and deploys. The first deploy notices that External Secrets, Prometheus/Grafana, Loki and Alloy are
missing and installs them (about 10-15 minutes), then deploys the app. To run it by hand on the server instead:
```bash
srv
sudo -i; export PATH=$PATH:/snap/bin; TAG=<sha-of-a-cd-run>
mkdir -p /opt/dv/releases/$TAG && gcloud storage cp gs://dv-s23069584-0878-artifacts/releases/$TAG.tgz - | tar -xz -C /opt/dv/releases/$TAG
bash /opt/dv/releases/$TAG/ops/deploy.sh $TAG
```
Evidence: `kubectl get nodes -o wide`, `kubectl get deploy,svc,ingress,hpa,pvc -A`, `curl http://<ip>/info`,
pipeline run link, `gcloud artifacts docker images list <registry>` (SHA + semver tags), `docker images` size + `id` output from the `image` job.

## 4. Database proof (report section 7)
```bash
# least privilege (run in the postgres pod; passwords from the mounted secrets)
kubectl -n dv-s23069584-0878 exec -it dv-s23069584-0878-postgres-0 -- bash
PGPASSWORD=$(cat /secrets/app-ro/password) psql -h localhost -U app_ro -d photos -c "INSERT INTO items(title) VALUES('x')"   # ERROR permission denied
PGPASSWORD=$(cat /secrets/app-rw/password) psql -h localhost -U app_rw -d photos -c "DROP TABLE items"                          # ERROR must be owner
PGPASSWORD=$(cat /secrets/app-rw/password) psql -h localhost -U app_rw -d photos -c "INSERT INTO items(title) VALUES('ok') RETURNING id"  # works
# weak password rejected by the server (passwordcheck) and by our policy gate
PGPASSWORD=$(cat /secrets/superuser/password) psql -h localhost -U pgsuper -d photos -c "ALTER ROLE app_ro PASSWORD 'short1'"  # ERROR password is too short
exit
sudo ops/rotate-db-password.sh app_ro 'Short1'                                            # REJECTED (policy), exit 3
curl -s -XPOST http://<ip>/api/admin/check-password -H 'content-type: application/json' -d '{"password":"<strong-16-char-password>"}'
```
**DB not public (from your laptop):** `nc -vz -w5 <ip> 5432` and `nc -vz -w5 <agent_private_ip> 5432` → timeout/refused. Screenshot.

**Backups + restore:**
```bash
kubectl -n dv-s23069584-0878 create job --from=cronjob/dv-s23069584-0878-pg-backup manual-backup-1
kubectl -n dv-s23069584-0878 logs job/manual-backup-1
gcloud storage ls gs://dv-s23069584-0878-backups/postgres/        # + lifecycle rule screenshot (age 7 days)
kubectl -n dv-s23069584-0878 get cronjob                           # schedule 13 3 * * *
# restore test
curl -XPOST http://<ip>/api/photos -H 'content-type: application/json' -d '{"title":"before-restore"}'
# drop the data (as admin), then restore from the latest backup with the ops image:
kubectl -n dv-s23069584-0878 run restore --rm -it --restart=Never --image=<registry>/ops:<tag> \
  --overrides='{"spec":{"imagePullSecrets":[{"name":"gar-pull"}]}}' --env=CONFIRM=yes \
  --env=PGHOST=dv-s23069584-0878-postgres --env=PGUSER=admin --env=PGDATABASE=photos \
  --env=BACKUP_BUCKET=dv-s23069584-0878-backups --env=PGPASSWORD=<admin password, typed from Secret Manager> \
  --command -- /ops/restore.sh latest
curl http://<ip>/api/photos     # data is back
```
**ClickHouse:** `kubectl -n dv-s23069584-0878 exec dv-s23069584-0878-clickhouse-0 -- clickhouse-client -u analytics --password "$CLICKHOUSE_PASSWORD" -q "SELECT action, count() FROM campus.events GROUP BY action"`.

## 5. Orchestration proof (report section 6)
* Probes/limits: `kubectl -n dv-s23069584-0878 describe deploy dv-s23069584-0878-app | grep -A3 -E 'Liveness|Readiness|Limits'`.
* **HPA scaling (target 60%):** `hey -z 90s -c 40 http://<ip>/api/photos` (or `ab`), meanwhile
  `kubectl -n dv-s23069584-0878 get hpa -w` → replicas 2 → more. Screenshot before/after.
* **Node failure drill:** `kubectl cordon dv-s23069584-0878-server && kubectl drain dv-s23069584-0878-server --ignore-daemonsets --delete-emptydir-data`
  while `watch -n1 curl -s -o /dev/null -w '%{http_code}\n' http://<ip>/readyz` shows 200 all the time;
  `kubectl get pods -o wide` shows pods on the agent; then `kubectl uncordon dv-s23069584-0878-server`.
* **Zero-error rolling update + rollback:** run `hey -z 60s http://<ip>/api/photos` while merging a change
  (new SHA) → "Status code distribution: [200] N responses". Then Actions → rollback → Run (empty tag) and show the old image.

## 6. Secrets rotation (section 8)
```bash
srv; sudo ops/rotate-db-password.sh app_rw  # or: sudo bash /opt/dv/current/ops/rotate-db-password.sh app_rw
curl http://<ip>/readyz                      # still 200 with the new password
```
Proof nothing leaks: gitleaks run output on the whole history (`ci` job) and
`docker history --no-trunc <image>` has no secrets.

## 7. Monitoring and logging (sections 10, 11)
* `kubectl -n monitoring port-forward svc/dv-s23069584-0878-prom-grafana 3000:80` and `...-prom-prometheus 9090:9090`
  (through `gcloud compute ssh ... -- -L 3000:localhost:3000`). Screenshot: Targets all UP (app, node, postgres-exporter),
  the dashboard, Alerts page.
* **Fire an alert on purpose:** scale PostgreSQL to 0 (`kubectl -n dv-s23069584-0878 scale sts dv-s23069584-0878-postgres --replicas=0`),
  hit `/api/photos` for 2 minutes → 5xx → `PhotoGalleryHighErrorRate` fires; scale back to 1. Screenshot of the firing alert.
* **Trace one request:** `curl -si http://<ip>/info | grep -i x-request-id`, then in Grafana Explore (Loki):
  `{namespace="dv-s23069584-0878"} | json | request_id="<id>"`. Retention: 168h (ADR 0003).

## 8. Security gates demo (section 9)
Open a PR that adds a fake secret (an obviously fake token in a test file) or a weak policy value → `ci` fails →
screenshot → fix → green. Same idea with `PASSWORD_MIN_LENGTH=8` in `scripts/check_password_policy.py`.

## 9. Terraform proof + teardown (sections 13, 15)
```bash
terraform plan                       # clean after apply
terraform destroy                    # keep the output
terraform apply                      # platform comes back from zero (run seed-secrets + first deploy again)
terraform destroy                    # at the very end
```
Pricing Calculator link: e2-medium + e2-standard-2, Cloud NAT, static IP, 8 secrets, Cloud Storage, Artifact Registry.

## Keep to the clock
Take screenshots as you go. Every item above maps to a numbered section of `docs/REPORT.md`.
