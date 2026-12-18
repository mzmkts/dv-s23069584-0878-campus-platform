#!/usr/bin/env bash
# Rotate one database password end to end (run on the k3s server, e.g. through IAP SSH):
#   new value -> Secret Manager -> ALTER ROLE -> External Secrets sync -> pods restart.
# The password policy (min 16, upper+lower+digit) is enforced here, which is the only
# door through which role passwords are changed.
set -euo pipefail

PREFIX="${PREFIX:-dv-s23069584-0878}"
NS="${NS:-dv-s23069584-0878}"
PROJECT="${GCP_PROJECT_ID:-$(curl -sf -H 'Metadata-Flavor: Google' http://169.254.169.254/computeMetadata/v1/project/project-id)}"
export PATH="$PATH:/snap/bin"
export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
MIN_LEN=16

usage() {
  cat <<EOF
Usage: $(basename "$0") <app_rw|app_ro|admin> [new-password]

Run on the k3s server (gcloud + kubectl). Without [new-password] a random one is generated. A password that breaks the policy
(min ${MIN_LEN} chars, upper + lower + digit) is rejected with exit code 3.
Exit codes: 0 ok, 2 bad usage, 3 policy violation, 1 failure.
EOF
}
[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && { usage; exit 0; }
ROLE="${1:-}"
case "$ROLE" in app_rw | app_ro | admin) ;; *) usage >&2; exit 2 ;; esac

NEW="${2:-$(openssl rand -base64 96 | tr -dc 'A-Za-z0-9' | head -c 24)}"
if ! { [[ ${#NEW} -ge $MIN_LEN && "$NEW" =~ [A-Z] && "$NEW" =~ [a-z] && "$NEW" =~ [0-9] ]]; }; then
  echo "REJECTED: password violates policy (min ${MIN_LEN} chars, upper+lower+digit)" >&2
  exit 3
fi
[[ "$NEW" =~ ^[A-Za-z0-9]+$ ]] || { echo "REJECTED: use letters and digits only (safe in URLs)" >&2; exit 3; }

SECRET_ID="${PREFIX}-db-${ROLE//_/-}"
POD="${PREFIX}-postgres-0"
SU_PW="$(gcloud secrets versions access latest --secret "${PREFIX}-db-superuser" --project "$PROJECT")"

echo "1/4 change the role inside PostgreSQL"
kubectl -n "$NS" exec -i "$POD" -- env PGPASSWORD="$SU_PW" \
  psql -v ON_ERROR_STOP=1 -U pgsuper -d photos -v pw="$NEW" -v role="$ROLE" <<'SQL'
SET password_encryption = 'scram-sha-256';
ALTER ROLE :"role" PASSWORD :'pw';
SQL

echo "2/4 store the new value in Secret Manager (new version)"
printf '%s' "$NEW" | gcloud secrets versions add "$SECRET_ID" --project "$PROJECT" --data-file=- >/dev/null

echo "3/4 force External Secrets to sync now"
kubectl -n "$NS" annotate externalsecret "${PREFIX}-db-${ROLE//_/-}" force-sync="$(date +%s)" --overwrite >/dev/null
sleep 8

echo "4/4 restart consumers so they pick up the new value"
case "$ROLE" in
  app_rw) kubectl -n "$NS" rollout restart deployment "${PREFIX}-app"
          kubectl -n "$NS" rollout status deployment "${PREFIX}-app" --timeout=180s ;;
  app_ro) kubectl -n "$NS" rollout restart deployment "${PREFIX}-postgres-exporter"
          kubectl -n "$NS" rollout status deployment "${PREFIX}-postgres-exporter" --timeout=120s ;;
  admin)  echo "admin is used only by the migration Job and by restore: no restart needed" ;;
esac
echo "rotated ${ROLE}; verify with ops/healthcheck.sh http://<server-ip>"
