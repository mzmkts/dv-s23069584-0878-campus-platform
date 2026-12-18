# ---------------- Container registry (Artifact Registry) ----------------
# One Docker repository, two images: campus-app and ops.
resource "google_artifact_registry_repository" "images" {
  location      = var.region
  repository_id = "${var.resource_prefix}-images"
  format        = "DOCKER"
  description   = "photo-gallery images (tag = git SHA or semver, never latest)"

  docker_config {
    immutable_tags = true # a tag can never be silently replaced
  }

  depends_on = [google_project_service.apis]
}

# ---------------- Object storage (Cloud Storage) ----------------
locals {
  # bucket => days after which objects expire (null = keep)
  buckets = {
    files     = { name = "${var.resource_prefix}-files", expire_days = null }                        # photo uploads (STORAGE_BACKEND=gcs)
    backups   = { name = "${var.resource_prefix}-backups", expire_days = var.backup_retention_days } # variant: 7 days
    artifacts = { name = "${var.resource_prefix}-artifacts", expire_days = 7 }                       # k8s bundles uploaded by CD
  }
}

resource "google_storage_bucket" "b" {
  for_each                    = local.buckets
  name                        = each.value.name
  location                    = var.region
  force_destroy               = true
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  # Variant backup_retention_days: old backups are deleted by this lifecycle rule,
  # not by a script, so a broken script can never remove backups early.
  dynamic "lifecycle_rule" {
    for_each = each.value.expire_days == null ? [] : [each.value.expire_days]
    content {
      condition {
        age = lifecycle_rule.value
      }
      action {
        type = "Delete"
      }
    }
  }

  depends_on = [google_project_service.apis]
}
