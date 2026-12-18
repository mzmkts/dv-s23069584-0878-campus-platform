locals {
  # 10.164.0.0/16 -> public 10.164.1.0/24, private 10.164.11.0/24
  public_cidr  = cidrsubnet(var.vpc_cidr, 8, 1)
  private_cidr = cidrsubnet(var.vpc_cidr, 8, 11)
}

resource "google_compute_network" "main" {
  name                    = "${var.resource_prefix}-vpc"
  auto_create_subnetworks = false
  depends_on              = [google_project_service.apis]
}

resource "google_compute_subnetwork" "public" {
  name          = "${var.resource_prefix}-public"
  network       = google_compute_network.main.id
  region        = var.region
  ip_cidr_range = local.public_cidr
}

resource "google_compute_subnetwork" "private" {
  name                     = "${var.resource_prefix}-private"
  network                  = google_compute_network.main.id
  region                   = var.region
  ip_cidr_range            = local.private_cidr
  private_ip_google_access = true # Artifact Registry, GCS and Secret Manager without leaving Google's network
}

# ---- Cloud NAT: the private agent has no external IP, it reaches the internet only outbound ----
resource "google_compute_router" "main" {
  count   = var.enable_nat ? 1 : 0
  name    = "${var.resource_prefix}-router"
  network = google_compute_network.main.id
  region  = var.region
}

resource "google_compute_router_nat" "main" {
  count                              = var.enable_nat ? 1 : 0
  name                               = "${var.resource_prefix}-nat"
  router                             = google_compute_router.main[0].name
  region                             = var.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"

  subnetwork {
    name                    = google_compute_subnetwork.private.id
    source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
  }
}

# ---------------- Firewall (least privilege; GCP denies all other ingress) ----------------

# Only the entry node (tag dv-edge) is open to the internet, and only for web traffic.
resource "google_compute_firewall" "web" {
  name          = "${var.resource_prefix}-allow-web"
  network       = google_compute_network.main.name
  direction     = "INGRESS"
  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["dv-edge"]

  allow {
    protocol = "tcp"
    ports    = ["80", "443"]
  }
}

# Cluster-internal traffic (k3s API, flannel, kubelet): only between the two nodes.
resource "google_compute_firewall" "nodes" {
  name        = "${var.resource_prefix}-allow-nodes"
  network     = google_compute_network.main.name
  direction   = "INGRESS"
  source_tags = ["dv-node"]
  target_tags = ["dv-node"]

  allow {
    protocol = "all"
  }
}

# SSH only through Identity-Aware Proxy: nothing on port 22 is reachable from the internet.
resource "google_compute_firewall" "iap_ssh" {
  count         = var.iap_ssh ? 1 : 0
  name          = "${var.resource_prefix}-allow-iap-ssh"
  network       = google_compute_network.main.name
  direction     = "INGRESS"
  source_ranges = ["35.235.240.0/20"]
  target_tags   = ["dv-node"]

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}
