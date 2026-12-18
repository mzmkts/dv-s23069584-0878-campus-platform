output "network" {
  value = {
    vpc      = google_compute_network.main.name
    vpc_cidr = var.vpc_cidr
    public   = { name = google_compute_subnetwork.public.name, cidr = google_compute_subnetwork.public.ip_cidr_range }
    private  = { name = google_compute_subnetwork.private.name, cidr = google_compute_subnetwork.private.ip_cidr_range }
  }
}

output "server_public_ip" {
  description = "Open http://<ip>/ for the app."
  value       = google_compute_address.server.address
}

output "server_name" {
  description = "Shell: gcloud compute ssh <name> --zone <zone> --tunnel-through-iap"
  value       = google_compute_instance.server.name
}

output "agent_name" {
  value = google_compute_instance.agent.name
}

output "agent_private_ip" {
  description = "PostgreSQL/ClickHouse run on this node. It has no external IP."
  value       = google_compute_instance.agent.network_interface[0].network_ip
}

output "registry" {
  description = "Images: <registry>/campus-app:<tag> and <registry>/ops:<tag>"
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.images.repository_id}"
}

output "bucket_files" {
  value = google_storage_bucket.b["files"].name
}

output "bucket_backups" {
  value = google_storage_bucket.b["backups"].name
}

output "bucket_artifacts" {
  value = google_storage_bucket.b["artifacts"].name
}

output "github_variables" {
  description = "Create these as GitHub repository VARIABLES (Settings -> Secrets and variables -> Actions -> Variables)."
  value = {
    GCP_PROJECT_ID   = var.project_id
    GCP_REGION       = var.region
    GCP_ZONE         = var.zone
    SERVER_NAME      = google_compute_instance.server.name
    SERVER_IP        = google_compute_address.server.address
    GCP_WIF_PROVIDER = google_iam_workload_identity_pool_provider.github.name
    GCP_CI_SA        = google_service_account.ci.email
  }
}

output "secret_ids" {
  value = [for s in google_secret_manager_secret.app : s.secret_id]
}
