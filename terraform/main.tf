# 1. Artifact Registry for platform and SRE Copilot images
resource "google_artifact_registry_repository" "platform_lab" {
  location      = var.region
  repository_id = "platform-lab"
  description   = "Platform engineering lab container repository"
  format        = "DOCKER"
}

# 2. GKE Autopilot Cluster (cost-efficient: pay per pod vCPU/RAM, no idle node tax)
resource "google_container_cluster" "autopilot" {
  name                = var.cluster_name
  location            = var.region
  enable_autopilot    = true
  deletion_protection = false

  resource_labels = {
    owner = var.owner
  }

  release_channel {
    channel = "REGULAR"
  }

  ip_allocation_policy {}
}

# 3. Dedicated least-privilege Service Account for the SRE Copilot
resource "google_service_account" "sre_copilot" {
  account_id   = "sre-copilot-sa"
  display_name = "SRE Copilot Read-Only + Vertex AI SA"
}

resource "google_project_iam_member" "sre_copilot_roles" {
  for_each = toset([
    "roles/aiplatform.user",
    "roles/container.viewer",
    "roles/monitoring.viewer",
  ])
  project = var.project_id
  role    = each.key
  member  = "serviceAccount:${google_service_account.sre_copilot.email}"
}

# 4. Cloud Run v2 service for SRE Copilot
# Pitfall handled: >= 512Mi memory AND cpu_idle = true for scale-to-zero cost control
resource "google_cloud_run_v2_service" "sre_copilot" {
  name     = "sre-copilot"
  location = var.region
  ingress  = "INGRESS_TRAFFIC_ALL"

  template {
    service_account = google_service_account.sre_copilot.email

    scaling {
      min_instance_count = 0
      max_instance_count = 2
    }

    containers {
      image = var.copilot_image

      resources {
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
        cpu_idle = true
      }

      env {
        name  = "GOOGLE_CLOUD_PROJECT"
        value = var.project_id
      }
      env {
        name  = "GOOGLE_CLOUD_LOCATION"
        value = "global"
      }
      env {
        name  = "GEMINI_MODEL"
        value = "gemini-2.5-flash"
      }
    }
  }
}

# 5. Cloud Monitoring Custom Service, SLO, and Alert Policy
resource "google_monitoring_custom_service" "copilot_service" {
  service_id   = "sre-copilot-service"
  display_name = "SRE Copilot Service"

  user_labels = {
    owner = var.owner
  }
}

resource "google_monitoring_slo" "copilot_availability" {
  service             = google_monitoring_custom_service.copilot_service.service_id
  slo_id              = "sre-copilot-availability-99"
  display_name        = "99% Availability (28-day rolling)"
  goal                = 0.99
  rolling_period_days = 28

  request_based_sli {
    good_total_ratio {
      good_service_filter  = "metric.type=\"run.googleapis.com/request_count\" resource.type=\"cloud_run_revision\" resource.label.\"service_name\"=\"sre-copilot\" metric.label.\"response_code_class\"!=\"5xx\""
      total_service_filter = "metric.type=\"run.googleapis.com/request_count\" resource.type=\"cloud_run_revision\" resource.label.\"service_name\"=\"sre-copilot\""
    }
  }

  depends_on = [google_cloud_run_v2_service.sre_copilot]
}

resource "google_monitoring_notification_channel" "email" {
  count        = var.alert_email != "" ? 1 : 0
  display_name = "Platform Lab Email"
  type         = "email"
  labels = {
    email_address = var.alert_email
  }
}

resource "google_monitoring_alert_policy" "cloudrun_5xx" {
  display_name = "SRE Copilot High 5xx Rate"
  combiner     = "OR"

  user_labels = {
    owner = var.owner
  }

  conditions {
    display_name = "Cloud Run 5xx request count > 5 in 5m"
    condition_threshold {
      filter          = "resource.type = \"cloud_run_revision\" AND resource.labels.service_name = \"sre-copilot\" AND metric.type = \"run.googleapis.com/request_count\" AND metric.labels.response_code_class = \"5xx\""
      duration        = "300s"
      comparison      = "COMPARISON_GT"
      threshold_value = 5
      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_RATE"
      }
    }
  }

  notification_channels = var.alert_email != "" ? [google_monitoring_notification_channel.email[0].id] : []

  alert_strategy {
    auto_close = "1800s"
  }
}
