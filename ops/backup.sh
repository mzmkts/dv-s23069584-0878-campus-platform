#!/usr/bin/env bash
# PostgreSQL logical backup -> Google Cloud Storage. Runs as a Kubernetes CronJob (variant schedule
# "13 3 * * *" UTC) and can be run by hand on any machine that has pg_dump + curl + jq.
# Retention is NOT handled here: the bucket's lifecycle rule deletes objects after
# backup_retention_days (terraform/storage.tf).
set -euo pipefail
# shellcheck source=ops/gcs.sh
source "$(dirname "${BASH_SOURCE[0]}")/gcs.sh"

usage() {
  cat <<EOF
Usage: $(basename "$0")            (configuration through environment variables)

Required:
  BACKUP_BUCKET        GCS bucket name, e.g. dv-s23069584-0878-backups
  PGHOST               database host
  PGUSER               role used for the dump (app_ro is enough)
  PGPASSWORD_FILE      file that contains the password (or set PGPASSWORD)
Cloud auth: inside the cluster the node service account (metadata server); elsewhere
  export GCS_ACCESS_TOKEN="$(gcloud auth print-access-token)".
Optional:
  PGDATABASE (photos)  PGPORT (5432)  BACKUP_PREFIX (postgres)

Exit codes: 0 ok, 1 dump/upload failed, 2 bad configuration.
EOF
}

[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && { usage; exit 0; }

for v in BACKUP_BUCKET PGHOST PGUSER; do
  [[ -n "${!v:-}" ]] || { echo "ERROR: $v is not set" >&2; usage >&2; exit 2; }
done
if [[ -n "${PGPASSWORD_FILE:-}" ]]; then
  [[ -r "$PGPASSWORD_FILE" ]] || { echo "ERROR: cannot read $PGPASSWORD_FILE" >&2; exit 2; }
  PGPASSWORD="$(tr -d '\n' < "$PGPASSWORD_FILE")"
fi
[[ -n "${PGPASSWORD:-}" ]] || { echo "ERROR: set PGPASSWORD_FILE or PGPASSWORD" >&2; exit 2; }
export PGPASSWORD PGHOST PGUSER
export PGDATABASE="${PGDATABASE:-photos}" PGPORT="${PGPORT:-5432}"

PREFIX="${BACKUP_PREFIX:-postgres}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
KEY="${PREFIX}/${PGDATABASE}-${STAMP}.sql.gz"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
FILE="$TMP/dump.sql.gz"

echo "$(date -u +%FT%TZ) backup start db=${PGDATABASE} host=${PGHOST} -> gs://${BACKUP_BUCKET}/${KEY}"

# --no-owner/--no-privileges: restore is done by `admin`, grants come from default privileges
pg_dump --no-owner --no-privileges --clean --if-exists --format=plain | gzip -9 > "$FILE"

gzip -t "$FILE"                                   # archive is readable
SIZE="$(wc -c < "$FILE")"
[[ "$SIZE" -gt 200 ]] || { echo "ERROR: dump is suspiciously small ($SIZE bytes)" >&2; exit 1; }

gcs_put "$FILE" "$BACKUP_BUCKET" "$KEY"
gcs_head "$BACKUP_BUCKET" "$KEY" >/dev/null   # really there

echo "$(date -u +%FT%TZ) backup ok key=${KEY} bytes=${SIZE}"
