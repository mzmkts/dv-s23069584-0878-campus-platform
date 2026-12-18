# ADR 0001: k3s on two VMs instead of EKS or kind

Status: accepted

## Context
The variant requires `k3s-2-nodes`: a real multi-node cluster on cloud VMs, with a node-failure
drill. Budget is free-tier credits.

## Decision
One k3s **server** (public subnet, runs Traefik, the entry point) and one k3s **agent** (private
subnet, runs the stateful workloads). Both are created by Terraform with cloud-init user data; the
join token is read from Secret Manager at boot.

## Alternatives considered
* **GKE**: managed control plane and extra cost/complexity, not required by the variant; k3s on VMs shows the cluster internals.
* **kind/k3d locally**: the rubric caps orchestration at half when it is shown only on a local cluster.
* **k3s single node**: does not allow a real drain/reschedule drill.

## Consequences
* Stateful pods (PostgreSQL, ClickHouse, Prometheus, Loki) are pinned to the agent (`dv/tier=data`)
  because `local-path` volumes cannot move between nodes. The failure drill therefore drains the
  **server** node: stateless pods and Traefik reschedule to the agent and the app keeps answering.
* The k3s control plane is a single point of failure (acceptable for a course project).
