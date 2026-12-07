output "artifact_registry_repo" {
  value = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.platform_lab.repository_id}"
}

output "gke_cluster_name" {
  value = google_container_cluster.autopilot.name
}

output "sre_copilot_url" {
  value = google_cloud_run_v2_service.sre_copilot.uri
}

output "monitoring_service_id" {
  value = google_monitoring_custom_service.copilot_service.service_id
}
