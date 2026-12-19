output "name" {
  description = "Name of the MariaDB resource."
  value       = kubernetes_manifest.mariadb.manifest.metadata.name
}

output "host" {
  description = "Host to connect to: the service that follows the primary."
  value       = "${kubernetes_manifest.mariadb.manifest.metadata.name}-primary"
}

output "root_password_secret_name" {
  description = "Secret with the root password (key password)."
  value       = kubernetes_secret_v1.root_password.metadata[0].name
}
