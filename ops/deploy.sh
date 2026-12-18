#!/usr/bin/env bash
# Deploys one release to the k3s cluster. Runs ON the k3s server VM; CD triggers it
# through an IAP-tunnelled SSH session (no public SSH, no kubeconfig leaves the VM, no
# long-lived keys in CI).
#
#   deploy.sh <tag>            tag = git SHA (or v1.2.3) of images already in Artifact Registry
#
# The k8s bundle for the release is downloaded from the artifacts bucket
# (gs://<prefix>-artifacts/releases/<tag>.tgz, uploaded by CI) unless already present.
set -euo pipefail

PREFIX="${PREFIX:-dv-s23069584-0878}"
NS="$PREFIX"
export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
export PATH="$PATH:/snap/bin"

usage() {
  cat <<USAGE
Usage: $(basename "$0") <image-tag> [--first-time]
  <image-tag>    tag of campus-app and ops in ${PREFIX}-images (never "latest")
  --first-time   force (re)installing External Secrets + monitoring + logging (bootstrap-cluster.sh);
                 done automatically when they are missing
Exit codes: 0 ok, 1 deployment failed (previous revision restored), 2 bad usage.
USAGE
}
[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && { usage; exit 0; }
TAG="${1:-}"
[[ -n "$TAG" ]] || { usage >&2; exit 2; }
[[ "$TAG" != "latest" ]] || { echo "ERROR: refusing to deploy 'latest'" >&2; exit 2; }
FIRST="${2:-}"

md() { curl -sf -H 'Metadata-Flavor: Google' "http://169.254.169.254/computeMetadata/v1/$1"; }
PROJECT_ID="$(md project/project-id)"
ZONE="$(md instance/zone | awk -F/ '{print $NF}')"
REGION="${ZONE%-*}"
REGISTRY="${REGION}-docker.pkg.dev/${PROJECT_ID}/${PREFIX}-images"

export PROJECT_ID REGION REGISTRY
export APP_IMAGE="${REGISTRY}/campus-app:${TAG}"
export OPS_IMAGE="${REGISTRY}/ops:${TAG}"
export BUCKET_FILES="${PREFIX}-files"
export BUCKET_BACKUPS="${PREFIX}-backups"
export GIT_SHA="${TAG}"
export APP_VERSION="${TAG}"
# shellcheck disable=SC2016
VARS='${PROJECT_ID} ${REGION} ${REGISTRY} ${APP_IMAGE} ${OPS_IMAGE} ${BUCKET_FILES} ${BUCKET_BACKUPS} ${GIT_SHA} ${APP_VERSION}'

REL="/opt/dv/releases/${TAG}"
if [[ ! -d "$REL/k8s" ]]; then
  mkdir -p "$REL"
  gcloud storage cp "gs://${PREFIX}-artifacts/releases/${TAG}.tgz" - | tar -xz -C "$REL"
fi
cd "$REL"

# render with envsubst (only our variables) and apply
apply_files() { awk 'FNR==1{print "---"}1' "$@" | envsubst "$VARS" | kubectl apply -f -; }

echo "== release ${TAG}: image ${APP_IMAGE}"

# registry credential (kubelet pulls with a short-lived token of the node's service account)
kubectl get ns "$NS" >/dev/null 2>&1 || kubectl create ns "$NS"
kubectl -n "$NS" create secret docker-registry gar-pull \
  --docker-server="${REGION}-docker.pkg.dev" --docker-username=oauth2accesstoken \
  --docker-password="$(gcloud auth print-access-token)" \
  --dry-run=client -o yaml | kubectl apply -f -

if [[ "$FIRST" == "--first-time" ]] || ! kubectl get crd externalsecrets.external-secrets.io >/dev/null 2>&1 \
   || ! kubectl get crd prometheusrules.monitoring.coreos.com >/dev/null 2>&1; then
  echo "== add-ons missing: installing External Secrets, monitoring and logging (first deploy)"
  bash "$REL/ops/bootstrap-cluster.sh"
fi

echo "== bootstrap objects (namespace, secret store, external secrets, registry refresh)"
apply_files k8s/00-bootstrap/*.yaml

echo "== data layer (PostgreSQL, ClickHouse, exporter)"
apply_files k8s/10-data/*.yaml
kubectl -n "$NS" rollout status statefulset/"${PREFIX}-postgres" --timeout=300s
kubectl -n "$NS" rollout status statefulset/"${PREFIX}-clickhouse" --timeout=300s

echo "== schema migration (as admin)"
kubectl -n "$NS" delete job "${PREFIX}-migrate" --ignore-not-found
apply_files k8s/20-migrate/*.yaml
kubectl -n "$NS" wait --for=condition=complete job/"${PREFIX}-migrate" --timeout=240s

echo "== application"
apply_files k8s/30-app/*.yaml
if ! kubectl -n "$NS" rollout status deployment/"${PREFIX}-app" --timeout=300s; then
  echo "!! rollout failed, restoring previous revision" >&2
  kubectl -n "$NS" rollout undo deployment/"${PREFIX}-app" || true
  exit 1
fi

echo "== scheduled backups"
apply_files k8s/40-backup/*.yaml

if kubectl get crd prometheusrules.monitoring.coreos.com >/dev/null 2>&1; then
  echo "== monitoring objects (ServiceMonitors, alert rules, dashboards)"
  kubectl kustomize k8s/monitoring | kubectl apply -f -
fi

ln -sfn "$REL" /opt/dv/current
echo "$TAG" > /opt/dv/current.tag
echo "deployed ${TAG}"
