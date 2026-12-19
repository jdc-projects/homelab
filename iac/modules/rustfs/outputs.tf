output "service_name" {
  description = "Name of the Service."
  value       = local.service_name

  depends_on = [helm_release.rustfs]
}

output "endpoint" {
  description = "host:port of the S3 API inside the namespace. It speaks plain HTTP."
  value       = "${local.service_name}:${local.port}"

  depends_on = [helm_release.rustfs]
}

output "access_key" {
  description = "Access key (the root user)."
  value       = random_password.username.result
  sensitive   = true
}

output "secret_key" {
  description = "Secret key."
  value       = random_password.password.result
  sensitive   = true
}
