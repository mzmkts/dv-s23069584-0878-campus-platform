data "google_compute_image" "ubuntu" {
  family  = "ubuntu-2404-lts-amd64"
  project = "ubuntu-os-cloud"
}

# ---------------- k3s server: public subnet, the only internet entry point ----------------
resource "google_compute_address" "server" {
  name         = "${var.resource_prefix}-server-ip"
  region       = var.region
  address_type = "EXTERNAL"
  depends_on   = [google_project_service.apis]
}

resource "google_compute_instance" "server" {
  name         = "${var.resource_prefix}-server"
  machine_type = var.server_machine_type
  zone         = var.zone
  tags         = ["dv-edge", "dv-node"]
  labels       = { role = "k3s-server" }

  allow_stopping_for_update = true

  boot_disk {
    initialize_params {
      image = data.google_compute_image.ubuntu.self_link
      size  = 30
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = google_compute_subnetwork.public.id
    access_config {
      nat_ip = google_compute_address.server.address
    }
  }

  service_account {
    email  = google_service_account.node.email
    scopes = ["cloud-platform"] # real access is limited by the IAM roles of the service account
  }

  shielded_instance_config {
    enable_secure_boot          = true
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  metadata = {
    enable-oslogin = "TRUE" # IAM-based SSH (through IAP), no SSH keys in metadata
    # Nothing in this script is secret: the join token is read from Secret Manager at boot.
    startup-script = templatefile("${path.module}/user_data/server.sh.tftpl", {
      prefix      = var.resource_prefix
      project_id  = var.project_id
      k3s_version = var.k3s_version
      public_ip   = google_compute_address.server.address
    })
  }

  depends_on = [
    google_secret_manager_secret_version.k3s_token,
    google_secret_manager_secret_iam_member.node_read,
  ]
}

# ---------------- k3s agent: private subnet, no external IP ----------------
resource "google_compute_instance" "agent" {
  name         = "${var.resource_prefix}-agent"
  machine_type = var.agent_machine_type
  zone         = var.zone
  tags         = ["dv-node"]
  labels       = { role = "k3s-agent" }

  allow_stopping_for_update = true

  boot_disk {
    initialize_params {
      image = data.google_compute_image.ubuntu.self_link
      size  = 50
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = google_compute_subnetwork.private.id
    # no access_config block = no external IP: not reachable from the internet
  }

  service_account {
    email  = google_service_account.node.email
    scopes = ["cloud-platform"]
  }

  shielded_instance_config {
    enable_secure_boot          = true
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  metadata = {
    enable-oslogin = "TRUE"
    startup-script = templatefile("${path.module}/user_data/agent.sh.tftpl", {
      prefix      = var.resource_prefix
      project_id  = var.project_id
      k3s_version = var.k3s_version
      server_ip   = google_compute_instance.server.network_interface[0].network_ip
    })
  }

  depends_on = [
    google_compute_router_nat.main,
    google_secret_manager_secret_iam_member.node_read,
  ]
}
