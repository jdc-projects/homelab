output "name" {
  description = "Name of the CloudNativePG Cluster."
  value       = kubernetes_manifest.cluster.manifest.metadata.name
}

output "host" {
  description = "Host to connect to: the service that follows the primary."
  value       = "${kubernetes_manifest.cluster.manifest.metadata.name}-rw"
}

output "database" {
  description = "Name of the database."
  value       = kubernetes_manifest.cluster.manifest.spec.bootstrap.initdb.database
}

output "username" {
  description = "Owner of the database."
  value       = local.owner
  sensitive   = true
}

output "password" {
  description = "The owner's password. Null if CloudNativePG generates the credentials."
  value       = one(random_password.password[*].result)
  sensitive   = true
}

output "credentials_secret_name" {
  description = "Secret with the credentials (keys username and password)."
  value       = var.do_generate_credentials ? kubernetes_secret_v1.credentials[0].metadata[0].name : "${var.name}-app"
}
