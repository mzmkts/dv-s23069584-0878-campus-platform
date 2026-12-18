# ADR 0003: Loki + Grafana Alloy for central logging (variant)

Status: accepted

## Context
Variant `logging_stack = loki-alloy`. The app writes one JSON line per request with a `request_id`.

## Decision
Grafana Alloy runs as a DaemonSet, discovers pods through the Kubernetes API and pushes their logs
to a single-binary Loki (filesystem storage on the data node). Grafana (from kube-prometheus-stack)
has Loki as a data source, so one request is traced with
`{namespace="dv-s23069584-0878"} | json | request_id="<id>"`.
**Retention is 7 days (168 h)** through the Loki compactor: enough to debug the last backup cycle,
matches the 7-day backup retention and keeps the 5 GiB volume small.

## Alternatives considered
* **Cloud Logging + Fluent Bit** (the other variant): paid per GB beyond the free allowance, and not my variant.
* **Promtail**: deprecated in favour of Alloy.
* **Loki in microservices / object-storage mode**: far more moving parts than a two-node cluster justifies.

## Consequences
Logs live on one node's disk: they are lost if that volume is lost. Acceptable for this scope.
