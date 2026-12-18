# ADR 0005: How CI/CD authenticates to GCP and reaches the cluster

Status: accepted

## Context
CI must push images and deploy without long-lived cloud keys, and without exposing the Kubernetes
API or public SSH to the internet.

## Decision
* **Workload Identity Federation:** GitHub's OIDC token is exchanged for short-lived credentials of the
  service account `dv-s23069584-0878-ci`. The provider only accepts tokens whose `repository` claim is
  this repository (`attribute_condition`).
* **Least privilege for that account:** push to the one Artifact Registry repository, write the
  artifacts bucket, and log in to the server with OS Login through IAP
  (`iap.tunnelResourceAccessor`, `compute.osAdminLogin` on that single instance).
* **Deploy through IAP-tunnelled SSH:** CI uploads a release bundle (`k8s/` + `ops/`) to Cloud Storage
  and runs `ops/deploy.sh <tag>` on the server. Port 22 accepts only Google's IAP range, port 6443
  stays private, no kubeconfig leaves the VM, and there are no SSH keys in GitHub.
* Production releases (`v*` tags) run behind the GitHub Environment `prod` with required reviewers.

## Alternatives considered
* Service-account JSON key in GitHub secrets: long-lived, forbidden by the rubric.
* kubeconfig as a GitHub secret with 6443 open: exposes the API server.
* A self-hosted runner on the VM: another long-running credential holder to patch.

## Consequences
The deploy path depends on IAP and OS Login working (checked in the runbook); the first connection
of a new identity can take a few seconds while the POSIX account is created.
