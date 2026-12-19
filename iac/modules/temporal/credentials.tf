resource "kubernetes_secret_v1" "temporal_secrets" {
  metadata {
    name      = "${var.name_prefix}-secrets"
    namespace = var.namespace
  }

  data = {
    POSTGRES_PWD = module.db.password
  }
}
