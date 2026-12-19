output "host" {
  description = "Host to connect to, on port 6379 without a password."
  value       = helm_release.valkey.name
}

output "url" {
  description = "Connection URL, without a database number."
  value       = "redis://${helm_release.valkey.name}:6379"
}
