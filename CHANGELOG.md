# Changelog

All notable changes. Format: [Keep a Changelog](https://keepachangelog.com), versioning: [SemVer](https://semver.org).

## [Unreleased]

## [1.0.0] - 2026-12-18
### Added
- Photo gallery API (`/api/photos`) and password policy with optional symbol rule.
- Terraform platform on Google Cloud: VPC 10.164.0.0/16, public/private subnets, Cloud NAT, 2-node k3s, Artifact Registry, Cloud Storage, Secret Manager.
- Kubernetes manifests: app with HPA (60%), PostgreSQL with admin/app_rw/app_ro, ClickHouse, backup CronJob.
- CI security gates (gitleaks, Trivy, pip-audit, IaC scan, password policy), CD, release and rollback workflows.
- Monitoring (alerts 3% / 400 ms), Loki + Alloy logging, runbook and ADRs.
### Fixed
- Production hardening found by the drills: Traefik HA + PDB, readiness check on object access, version in the pod template (correct after rollback), backup role can read sequences, healthcheck waits for the rolling update.
- Evidence log in `docs/EVIDENCE.md`.

## [0.2.0] - 2026-12-18
### Added
- CI: lint, tests and security gates.

## [0.1.0] - 2026-12-18
### Added
- Repository from template, variant applied, branch protection.
