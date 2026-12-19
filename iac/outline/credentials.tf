resource "random_id" "outline_secret_key" {
  byte_length = 32
}

resource "random_id" "outline_utils_secret" {
  byte_length = 32
}

resource "random_password" "keycloak_client_secret" {
  length  = 50
  numeric = true
  special = false
  upper   = true
}
