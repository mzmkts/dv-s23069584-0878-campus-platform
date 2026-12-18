# "ops" image: backup/restore/health scripts with the PostgreSQL client. No cloud CLI
# needed: Cloud Storage is reached with curl + the node's metadata-server token (ops/gcs.sh).
# Runs the backup CronJob in the cluster. Built and pushed by CI next to the app image.
FROM alpine:3.21
# apk upgrade pulls Alpine security fixes newer than the base image (keeps Trivy green)
RUN apk upgrade --no-cache \
 && apk add --no-cache bash curl jq gzip postgresql17-client \
 && adduser -D -u 10001 ops
COPY --chmod=0755 ops/backup.sh ops/restore.sh ops/healthcheck.sh ops/gcs.sh /ops/
USER ops
WORKDIR /ops
CMD ["/ops/backup.sh", "--help"]
