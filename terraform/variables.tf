variable "project_id" {
  description = "GCP Project ID"
  type        = string
  default     = "gcp-sre-lab-eazevedo"
}

variable "owner" {
  description = "Owner label applied to all GCP resources"
  type        = string
  default     = "eazevedo"
}

variable "region" {
  description = "Cheapest GCP region with GKE Autopilot, Cloud Run, and Vertex AI"
  type        = string
  default     = "us-central1"
}

variable "cluster_name" {
  description = "GKE Autopilot cluster name"
  type        = string
  default     = "lab-autopilot"
}

variable "copilot_image" {
  description = "Container image for the SRE Copilot Cloud Run service"
  type        = string
  default     = "us-docker.pkg.dev/cloudrun/container/hello"
}

variable "alert_email" {
  description = "Optional email for Cloud Monitoring alert notifications"
  type        = string
  default     = ""
}
