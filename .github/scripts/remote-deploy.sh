#!/usr/bin/env bash
# Runs a deployment (or rollback) on the k3s server from CI. Needs the environment
# variables GCP_PROJECT_ID, GCP_ZONE, SERVER_NAME (set from GitHub repository variables).
#   remote-deploy.sh <tag>          fetch the release bundle from GCS and run ops/deploy.sh <tag>
#   remote-deploy.sh --rollback     previous Deployment revision (ops/rollback.sh)
set -euo pipefail
PREFIX="${PREFIX:-dv-s23069584-0878}"
HERE="$(cd "$(dirname "$0")" && pwd)"

usage() { echo "Usage: $(basename "$0") <image-tag> | --rollback"; }
[[ $# -eq 1 ]] || { usage >&2; exit 2; }

if [[ "$1" == "--rollback" ]]; then
  CMD="sudo bash -c 'export PATH=\$PATH:/snap/bin; bash /opt/dv/current/ops/rollback.sh'"
else
  TAG="$1"
  REL="/opt/dv/releases/$TAG"
  CMD="sudo bash -c 'set -e; export PATH=\$PATH:/snap/bin; mkdir -p $REL; [ -d $REL/k8s ] || gcloud storage cp gs://$PREFIX-artifacts/releases/$TAG.tgz - | tar -xz -C $REL; bash $REL/ops/deploy.sh $TAG'"
fi

exec "$HERE/iap-run.sh" "$SERVER_NAME" "$GCP_ZONE" "$GCP_PROJECT_ID" "$CMD"
