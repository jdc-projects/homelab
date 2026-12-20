output "host" {
  description = "Host to connect to, on port 6379."
  value       = helm_release.valkey.name
}

# The username is spelled out because some clients send an empty one literally, which
# fails. Not marked sensitive: OpenTofu does that itself when it contains a password, and
# otherwise it would needlessly hide the plans of everything that uses it.
output "url" {
  description = "Connection URL, with the password if there is one and without a database number."
  value       = var.do_enable_auth ? "redis://default:${random_password.password[0].result}@${helm_release.valkey.name}:6379" : "redis://${helm_release.valkey.name}:6379"
}

output "password" {
  description = "Password of the default user. Null without do_enable_auth."
  value       = one(random_password.password[*].result)
  sensitive   = true
}

output "credentials_secret_name" {
  description = "Secret with the password. Null without do_enable_auth."
  value       = one(kubernetes_secret_v1.credentials[*].metadata[0].name)
}

output "credentials_secret_key" {
  description = "Key of the password in that secret."
  value       = local.password_key
}

output "pod_labels" {
  description = "Labels that select the Valkey pod, e.g. for a NetworkPolicy. The metrics port (9121) is on the same pod, so let Prometheus reach it."
  value = {
    "app.kubernetes.io/name"     = "valkey"
    "app.kubernetes.io/instance" = var.name
  }
}
