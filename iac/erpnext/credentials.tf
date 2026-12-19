resource "random_password" "erpnext_admin_password" {
  length  = 50
  numeric = true
  special = false
  upper   = true
}

resource "kubernetes_secret_v1" "erpnext_admin_password" {
  metadata {
    name      = "erpnext-admin-password"
    namespace = kubernetes_namespace_v1.erpnext.metadata[0].name
  }

  data = {
    password = random_password.erpnext_admin_password.result
  }
}

resource "random_password" "keycloak_client_secret" {
  length  = 50
  numeric = true
  special = false
  upper   = true
}

resource "kubernetes_secret_v1" "keycloak_client_secret" {
  metadata {
    name      = "keycloak-client-secret"
    namespace = kubernetes_namespace_v1.erpnext.metadata[0].name
  }

  data = {
    client-secret = random_password.keycloak_client_secret.result
  }
}
