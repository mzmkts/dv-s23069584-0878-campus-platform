# shellcheck shell=bash
# Tiny Google Cloud Storage client (curl + jq over the JSON API), sourced by backup.sh and
# restore.sh so the ops image needs no gcloud. Inside the cluster the access token comes from
# the metadata server (the node's service account: no keys). From a laptop use:
#   export GCS_ACCESS_TOKEN="$(gcloud auth print-access-token)"

gcs_token() {
  if [[ -n "${GCS_ACCESS_TOKEN:-}" ]]; then printf '%s' "$GCS_ACCESS_TOKEN"; return; fi
  curl -sf -H 'Metadata-Flavor: Google' \
    http://169.254.169.254/computeMetadata/v1/instance/service-accounts/default/token | jq -r .access_token
}

gcs_enc() { jq -rn --arg k "$1" '$k|@uri'; }

# gcs_put <file> <bucket> <object>
gcs_put() {
  curl -sf -X POST -H "Authorization: Bearer $(gcs_token)" -H 'Content-Type: application/gzip' \
    --data-binary @"$1" \
    "https://storage.googleapis.com/upload/storage/v1/b/$2/o?uploadType=media&name=$(gcs_enc "$3")" >/dev/null
}

# gcs_get <bucket> <object> <file>
gcs_get() {
  curl -sf -H "Authorization: Bearer $(gcs_token)" -o "$3" \
    "https://storage.googleapis.com/storage/v1/b/$1/o/$(gcs_enc "$2")?alt=media"
}

# gcs_head <bucket> <object>  (prints name and size, fails if the object does not exist)
gcs_head() {
  curl -sf -H "Authorization: Bearer $(gcs_token)" \
    "https://storage.googleapis.com/storage/v1/b/$1/o/$(gcs_enc "$2")?fields=name,size"
}

# gcs_latest <bucket> <prefix>  (name of the newest object, empty if none)
gcs_latest() {
  curl -sf -H "Authorization: Bearer $(gcs_token)" \
    "https://storage.googleapis.com/storage/v1/b/$1/o?prefix=$(gcs_enc "$2")&fields=items(name,updated)" \
    | jq -r '(.items // []) | sort_by(.updated) | last | .name // empty'
}
