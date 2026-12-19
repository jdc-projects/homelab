resource "kubernetes_secret" "temporal_secrets" {
  metadata {
    name      = "${var.name_prefix}-secrets"
    namespace = var.namespace
  }

  data = {
    POSTGRES_PWD = module.db.password
  }
}
