terraform {
  required_version = ">= 1.6.0"

  cloud {
    organization = "lab"
    hostname     = "terrakube-api.localhost"

    workspaces {
      name = "lab-dev"
    }
  }

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region

  default_labels = {
    owner = var.owner
  }
}
