resource "random_password" "vaultwarden_admin_token" {
  length  = 40
  numeric = true
  special = false
  upper   = true
}
