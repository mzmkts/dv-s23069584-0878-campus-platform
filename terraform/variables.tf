# ---- Personal variant (see ../variant.yaml) ----
variable "resource_prefix" {
  description = "Prefix of every cloud resource name (variant)."
  type        = string
  default     = "dv-s23069584-0878"
}

variable "vpc_cidr" {
  description = "VPC CIDR (variant). GCP VPCs have no single CIDR; the subnets are carved out of it."
  type        = string
  default     = "10.164.0.0/16"
}

variable "backup_retention_days" {
  description = "Backups expire after this many days (variant)."
  type        = number
  default     = 7
}

# ---- Environment ----
variable "project_id" {
  description = "GCP project id (create it in the console, e.g. dv-s23069584-0878-final)."
  type        = string
}

variable "region" {
  type    = string
  default = "us-central1"
}

variable "zone" {
  type    = string
  default = "us-central1-a"
}

variable "iap_ssh" {
  description = "Allow SSH only from Google's IAP range (35.235.240.0/20): used by `gcloud compute ssh --tunnel-through-iap`. No port 22 on the internet."
  type        = bool
  default     = true
}

variable "server_machine_type" {
  type    = string
  default = "e2-medium" # 2 vCPU, 4 GB
}

variable "agent_machine_type" {
  description = "Hosts the stateful workloads (PostgreSQL, ClickHouse, Prometheus, Loki)."
  type        = string
  default     = "e2-standard-2" # 2 vCPU, 8 GB
}

variable "enable_nat" {
  description = "Cloud NAT lets the private agent VM pull images and packages. Destroy everything when done."
  type        = bool
  default     = true
}

variable "github_repo" {
  description = "owner/repo allowed to use Workload Identity Federation (CI)."
  type        = string
  default     = "CHANGE-ME/dv-s23069584-0878-campus-platform"
}

variable "k3s_version" {
  type    = string
  default = "v1.31.4+k3s1"
}
