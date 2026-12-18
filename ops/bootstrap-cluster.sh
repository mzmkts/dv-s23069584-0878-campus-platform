#!/usr/bin/env bash
# One-time cluster add-ons, run on the k3s server by `deploy.sh <tag> --first-time`:
# External Secrets Operator, kube-prometheus-stack (Prometheus + Grafana), Loki, Alloy.
set -euo pipefail

PREFIX="${PREFIX:-dv-s23069584-0878}"
export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
HERE="$(cd "$(dirname "$0")/.." && pwd)"

usage() { echo "Usage: $(basename "$0")   (installs add-ons; idempotent)"; }
[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && { usage; exit 0; }

helm repo add external-secrets https://charts.external-secrets.io >/dev/null
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null
helm repo add grafana https://grafana.github.io/helm-charts >/dev/null
helm repo update >/dev/null

echo "== External Secrets Operator"
helm upgrade --install "${PREFIX}-eso" external-secrets/external-secrets \
  --namespace external-secrets --create-namespace --set installCRDs=true --wait --timeout 5m

echo "== cluster secret store (needed before any ExternalSecret can resolve)"
export PROJECT_ID="${PROJECT_ID:?PROJECT_ID must be exported (deploy.sh does it)}"
# shellcheck disable=SC2016
envsubst '${PROJECT_ID}' < "$HERE/k8s/00-bootstrap/secret-store.yaml" | kubectl apply -f -

echo "== namespaces"
for ns in monitoring logging; do kubectl get ns "$ns" >/dev/null 2>&1 || kubectl create ns "$ns"; done

echo "== Grafana admin password (Secret Manager -> External Secrets)"
kubectl apply -f "$HERE/k8s/monitoring/grafana-admin-externalsecret.yaml"

echo "== kube-prometheus-stack (Prometheus, Grafana, node-exporter, kube-state-metrics)"
helm upgrade --install "${PREFIX}-prom" prometheus-community/kube-prometheus-stack \
  --namespace monitoring -f "$HERE/k8s/monitoring/values-kube-prometheus-stack.yaml" --wait --timeout 10m

echo "== Loki (central logs, 7-day retention)"
kubectl apply -f "$HERE/k8s/logging/loki.yaml"
kubectl -n logging rollout status statefulset/"${PREFIX}-loki" --timeout=300s

echo "== Grafana Alloy (ships pod logs to Loki)"
helm upgrade --install "${PREFIX}-alloy" grafana/alloy \
  --namespace logging -f "$HERE/k8s/logging/values-alloy.yaml" --wait --timeout 5m

echo "add-ons ready"
