#!/usr/bin/env bash
# Generates policy-compliant secrets and stores them in GCP Secret Manager.
# Nothing is written to disk or git. Run once after `terraform apply` (the secrets exist
# as empty containers), from a machine where `gcloud auth login` works (your laptop).
set -euo pipefail

PREFIX="${PREFIX:-dv-s23069584-0878}"
PROJECT="${GCP_PROJECT_ID:-$(gcloud config get-value project 2>/dev/null)}"
MIN_LEN=16   # variant: password_min_length (symbol NOT required)

usage() {
  cat <<EOF
Usage: $(basename "$0") [--force]
Creates values for: db-superuser db-admin db-app-rw db-app-ro clickhouse-analytics
app-secret-key grafana-admin under "${PREFIX}-*" in project ${PROJECT:-<set GCP_PROJECT_ID>}.
Existing values are kept unless --force is given.
EOF
}
[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && { usage; exit 0; }
[[ -n "$PROJECT" ]] || { echo "ERROR: set GCP_PROJECT_ID or run gcloud config set project <id>" >&2; exit 2; }
FORCE=0; [[ "${1:-}" == "--force" ]] && FORCE=1

policy_ok() { # length >= MIN_LEN, upper + lower + digit
  local pw="$1"
  [[ ${#pw} -ge $MIN_LEN && "$pw" =~ [A-Z] && "$pw" =~ [a-z] && "$pw" =~ [0-9] ]]
}

gen() { # $1 = length (>= MIN_LEN); alphanumeric so it is safe inside URLs and shell
  local len="${1:-24}" pw
  while true; do
    pw="$(openssl rand -base64 96 | tr -dc 'A-Za-z0-9' | head -c "$len")"
    policy_ok "$pw" && { printf '%s' "$pw"; return; }
  done
}

put() {
  local len="$2" id="${PREFIX}-$1"
  if [[ $FORCE -eq 0 ]] && [[ -n "$(gcloud secrets versions list "$id" --project "$PROJECT" \
        --filter='state=ENABLED' --limit=1 --format='value(name)' 2>/dev/null)" ]]; then
    echo "keep   $id (already has a value)"; return
  fi
  gen "$len" | gcloud secrets versions add "$id" --project "$PROJECT" --data-file=- >/dev/null
  echo "set    $id"
}

put db-superuser 28
put db-admin 24
put db-app-rw 24
put db-app-ro 24
put clickhouse-analytics 24
put app-secret-key 48
put grafana-admin 20
echo "done. Values are only in Secret Manager."
