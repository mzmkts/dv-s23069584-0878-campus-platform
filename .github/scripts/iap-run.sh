#!/usr/bin/env bash
# Run a shell command on the k3s server through an IAP-tunnelled SSH session (OS Login,
# identity = the CI service account from Workload Identity Federation).
# Used by CD instead of public SSH: port 22 is not reachable from the internet.
set -euo pipefail

usage() { echo "Usage: $(basename "$0") <instance-name> <zone> <project> <command...>"; }
[[ $# -ge 4 ]] || { usage >&2; exit 2; }
INSTANCE="$1"; ZONE="$2"; PROJECT="$3"; shift 3
CMD="$*"

gcloud compute ssh "$INSTANCE" --zone "$ZONE" --project "$PROJECT" \
  --tunnel-through-iap --quiet \
  --ssh-flag="-o ServerAliveInterval=30" \
  --command "$CMD"
