#!/usr/bin/env bash
# Roll the application back. Runs on the k3s server (CD calls it through IAP SSH).
#   rollback.sh            go back to the previous Deployment revision (fastest)
#   rollback.sh <tag>      redeploy a specific earlier release (git SHA or vX.Y.Z)
set -euo pipefail

PREFIX="${PREFIX:-dv-s23069584-0878}"
NS="$PREFIX"
export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"

usage() {
  cat <<EOF
Usage: $(basename "$0") [<image-tag>]
Without a tag: kubectl rollout undo of ${PREFIX}-app. With a tag: ops/deploy.sh <tag>.
Exit codes: 0 ok, 1 failed.
EOF
}
[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && { usage; exit 0; }

if [[ -n "${1:-}" ]]; then
  exec "$(dirname "$0")/deploy.sh" "$1"
fi

kubectl -n "$NS" rollout history deployment/"${PREFIX}-app" | tail -5
kubectl -n "$NS" rollout undo deployment/"${PREFIX}-app"
kubectl -n "$NS" rollout status deployment/"${PREFIX}-app" --timeout=300s
kubectl -n "$NS" get deployment "${PREFIX}-app" -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}'
