resource "random_password" "keycloak_client_secret" {
  length  = 50
  numeric = true
  special = false
  upper   = true
}

resource "random_password" "n8n_encryption_key" {
  length  = 32
  numeric = true
  special = false
  upper   = true
}
