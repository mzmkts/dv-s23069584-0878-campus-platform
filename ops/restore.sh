#!/usr/bin/env bash
# Restore a PostgreSQL backup from Google Cloud Storage. DESTRUCTIVE: it drops and recreates the tables.
set -euo pipefail
# shellcheck source=ops/gcs.sh
source "$(dirname "${BASH_SOURCE[0]}")/gcs.sh"

usage() {
  cat <<EOF
Usage: CONFIRM=yes $(basename "$0") [latest | <gcs-object>]

Restores into \$PGDATABASE as \$PGUSER (use admin: it owns the tables).
Required env: BACKUP_BUCKET PGHOST PGUSER PGPASSWORD_FILE (or PGPASSWORD)
Optional env: PGDATABASE (photos) PGPORT (5432) BACKUP_PREFIX (postgres)

Examples:
  CONFIRM=yes $(basename "$0") latest
  CONFIRM=yes $(basename "$0") postgres/photos-20261216T031300Z.sql.gz
Exit codes: 0 ok, 1 restore failed, 2 bad usage/configuration.
EOF
}

[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && { usage; exit 0; }
WHICH="${1:-latest}"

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
[[ "${CONFIRM:-}" == "yes" ]] || { echo "ERROR: this overwrites data in ${PGDATABASE}; re-run with CONFIRM=yes" >&2; exit 2; }

PREFIX="${BACKUP_PREFIX:-postgres}"
if [[ "$WHICH" == "latest" ]]; then
  KEY="$(gcs_latest "$BACKUP_BUCKET" "${PREFIX}/")"
  [[ -n "$KEY" ]] || { echo "ERROR: no backups in gs://${BACKUP_BUCKET}/${PREFIX}/" >&2; exit 1; }
else
  KEY="$WHICH"
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
echo "$(date -u +%FT%TZ) restoring gs://${BACKUP_BUCKET}/${KEY} into ${PGDATABASE}@${PGHOST}"
gcs_get "$BACKUP_BUCKET" "$KEY" "$TMP/dump.sql.gz"
gzip -t "$TMP/dump.sql.gz"
gunzip -c "$TMP/dump.sql.gz" | psql -v ON_ERROR_STOP=1 --quiet -d "$PGDATABASE"
echo "$(date -u +%FT%TZ) restore ok key=${KEY}"
