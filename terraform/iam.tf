data "google_project" "this" {
  project_id = var.project_id
}

# ---------------------------------------------------------------------------
# Identity of the VMs ("no keys on any VM or pod"): a service account attached to
# the instances. Credentials come from the metadata server, nothing is downloaded.
# ---------------------------------------------------------------------------
resource "google_service_account" "node" {
  account_id   = "${var.resource_prefix}-node"
  display_name = "k3s nodes (${var.resource_prefix})"
  depends_on   = [google_project_service.apis]
}

# read every project secret (k3s token + app secrets)
resource "google_secret_manager_secret_iam_member" "node_read" {
  for_each  = merge({ for k, s in google_secret_manager_secret.app : k => s.id }, { k3s-token = google_secret_manager_secret.k3s_token.id })
  secret_id = each.value
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.node.email}"
}

# rotation script adds new versions of the app secrets (not of the k3s token)
resource "google_secret_manager_secret_iam_member" "node_rotate" {
  for_each  = google_secret_manager_secret.app
  secret_id = each.value.id
  role      = "roles/secretmanager.secretVersionAdder"
  member    = "serviceAccount:${google_service_account.node.email}"
}

resource "google_artifact_registry_repository_iam_member" "node_pull" {
  location   = google_artifact_registry_repository.images.location
  repository = google_artifact_registry_repository.images.name
  role       = "roles/artifactregistry.reader"
  member     = "serviceAccount:${google_service_account.node.email}"
}

resource "google_storage_bucket_iam_member" "node_buckets" {
  for_each = google_storage_bucket.b
  bucket   = each.value.name
  role     = "roles/storage.objectAdmin"
  member   = "serviceAccount:${google_service_account.node.email}"
}

# ---------------------------------------------------------------------------
# CI -> GCP without long-lived keys: Workload Identity Federation with GitHub OIDC.
# Only tokens issued for var.github_repo are accepted.
# ---------------------------------------------------------------------------
resource "google_service_account" "ci" {
  account_id   = "${var.resource_prefix}-ci"
  display_name = "GitHub Actions (${var.resource_prefix})"
  depends_on   = [google_project_service.apis]
}

resource "google_iam_workload_identity_pool" "gh" {
  workload_identity_pool_id = "${var.resource_prefix}-gh"
  display_name              = "GitHub Actions"
  depends_on                = [google_project_service.apis]
}

resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.gh.workload_identity_pool_id
  workload_identity_pool_provider_id = "github"
  display_name                       = "GitHub OIDC"

  attribute_mapping = {
    "google.subject"       = "assertion.sub"
    "attribute.repository" = "assertion.repository"
  }
  attribute_condition = "assertion.repository == \"${var.github_repo}\""

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

resource "google_service_account_iam_member" "ci_wif" {
  service_account_id = google_service_account.ci.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.gh.name}/attribute.repository/${var.github_repo}"
}

# push images
resource "google_artifact_registry_repository_iam_member" "ci_push" {
  location   = google_artifact_registry_repository.images.location
  repository = google_artifact_registry_repository.images.name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${google_service_account.ci.email}"
}

# upload release bundles
resource "google_storage_bucket_iam_member" "ci_artifacts" {
  bucket = google_storage_bucket.b["artifacts"].name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${google_service_account.ci.email}"
}

# deploy: SSH to the server through IAP with OS Login (no public SSH, no keys in GitHub)
resource "google_project_iam_member" "ci_viewer" {
  project = var.project_id
  role    = "roles/compute.viewer"
  member  = "serviceAccount:${google_service_account.ci.email}"
}

resource "google_project_iam_member" "ci_iap" {
  project = var.project_id
  role    = "roles/iap.tunnelResourceAccessor"
  member  = "serviceAccount:${google_service_account.ci.email}"
}

resource "google_compute_instance_iam_member" "ci_oslogin" {
  project       = var.project_id
  zone          = var.zone
  instance_name = google_compute_instance.server.name
  role          = "roles/compute.osAdminLogin"
  member        = "serviceAccount:${google_service_account.ci.email}"
}

resource "google_service_account_iam_member" "ci_act_as_node" {
  service_account_id = google_service_account.node.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.ci.email}"
}
