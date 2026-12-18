#!/usr/bin/env bash
# Health check of the running service. Exit 0 = healthy, 1 = something is wrong.
set -euo pipefail

usage() {
  cat <<EOF
Usage: $(basename "$0") <base-url> [expected-version]

Checks GET /healthz, GET /readyz (DB + storage) and GET /info on <base-url>.
If [expected-version] (or EXPECTED_SHA) is given, /info must report it, which proves
which release is serving traffic.
Env: HEALTH_TIMEOUT seconds per request (default 5), HEALTH_RETRIES (default 3)

Example: $(basename "$0") http://203.0.113.10
Exit codes: 0 healthy, 1 unhealthy, 2 bad usage.
EOF
}

[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && { usage; exit 0; }
[[ $# -ge 1 ]] || { usage >&2; exit 2; }
BASE="${1%/}"
WANT="${2:-${EXPECTED_SHA:-}}"
T="${HEALTH_TIMEOUT:-5}"
N="${HEALTH_RETRIES:-3}"

fail=0
check() {
  local path="$1" code
  for ((i = 1; i <= N; i++)); do
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time "$T" "${BASE}${path}" || true)"
    [[ "$code" == "200" ]] && { echo "OK   ${path} -> 200"; return 0; }
    sleep 2
  done
  echo "FAIL ${path} -> ${code:-no response}" >&2
  fail=1
}

check /healthz
check /readyz

# during a rolling update an old pod can still answer for a few seconds: wait for the expected version
info=""
for ((i = 1; i <= ${HEALTH_VERSION_WAIT:-12}; i++)); do
  info="$(curl -s --max-time "$T" "${BASE}/info" || true)"
  [[ -z "$WANT" ]] || grep -q "$WANT" <<<"$info" && break
  sleep 5
done
if [[ -z "$info" ]]; then
  echo "FAIL /info -> no response" >&2; fail=1
else
  echo "INFO ${info}"
  if [[ -n "$WANT" ]] && ! grep -q "$WANT" <<<"$info"; then
    echo "FAIL /info does not mention expected version/sha '${WANT}'" >&2; fail=1
  fi
fi

if [[ $fail -eq 0 ]]; then echo "healthy"; else echo "UNHEALTHY" >&2; exit 1; fi
