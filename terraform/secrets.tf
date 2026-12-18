# Secret *containers* only. Values are set outside Terraform by ops/seed-secrets.sh
# (generated on the fly, never written to a file in git). The one exception is the
# k3s join token, generated here because the VMs need it at first boot; it lives in
# Terraform state (git-ignored) and in Secret Manager, never in startup-script text.
#
# Secret ids may not contain "/", so the layout is <prefix>-<group>-<name>.

locals {
  secret_names = [
    "db-superuser",
    "db-admin",
    "db-app-rw",
    "db-app-ro",
    "clickhouse-analytics",
    "app-secret-key",
    "grafana-admin",
  ]
}

resource "google_secret_manager_secret" "app" {
  for_each  = toset(local.secret_names)
  secret_id = "${var.resource_prefix}-${each.value}"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

resource "random_password" "k3s_token" {
  length  = 48
  special = false
}

resource "google_secret_manager_secret" "k3s_token" {
  secret_id = "${var.resource_prefix}-k3s-token"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "k3s_token" {
  secret      = google_secret_manager_secret.k3s_token.id
  secret_data = random_password.k3s_token.result
}
