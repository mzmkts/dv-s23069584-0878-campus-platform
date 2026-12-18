# ADR 0004: Backups with pg_dump to Cloud Storage, expiry by lifecycle rule

Status: accepted

## Context
Variant: schedule `13 3 * * *` (UTC), retention 7 days. The database is self-hosted PostgreSQL.

## Decision
A Kubernetes **CronJob** (`k8s/40-backup`) runs `ops/backup.sh` at 03:13 UTC with `timeZone: Etc/UTC`.
It dumps as the read-only role `app_ro`, verifies the gzip, uploads to
`gs://dv-s23069584-0878-backups/postgres/` and checks the object exists. Retention is **not**
implemented in a script: a Cloud Storage lifecycle rule (Terraform) deletes objects after 7 days, so a
broken script can never delete backups early. `ops/restore.sh` restores the latest dump as `admin`
and requires `CONFIRM=yes`. The restore is rehearsed (drop data, restore, query).

## Alternatives considered
* **WAL archiving / PITR (pgBackRest, WAL-G)**: better RPO, much more to operate; a daily logical
  dump matches the variant's daily schedule.
* **Persistent Disk snapshots of the data volume**: crash-consistent only and tied to one node.
* **Backup as `admin`/superuser**: unnecessary privilege; `app_ro` has `SELECT` on every table.

## Consequences
RPO is up to 24 h. A logical dump restores into a fresh instance and across minor versions.
