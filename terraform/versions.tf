terraform {
  required_version = ">= 1.6"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Local state by default (terraform.tfstate is git-ignored).
  # Remote state in a GCS bucket is a plus: see backend.tf.example.
}

provider "google" {
  project = var.project_id
  region  = var.region
  zone    = var.zone

  default_labels = {
    project = var.resource_prefix
    course  = "css4003"
    managed = "terraform"
  }
}
