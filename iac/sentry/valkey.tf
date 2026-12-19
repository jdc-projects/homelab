# No password, like the cluster's other Valkeys: it has its own namespace and
# Service.
module "valkey" {
  source = "../modules/valkey"

  namespace = local.ns

  metrics_resources = {
    limits = { cpu = "2" }
  }
}
