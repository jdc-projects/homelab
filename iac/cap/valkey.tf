module "valkey" {
  source = "../modules/valkey"

  namespace = kubernetes_namespace_v1.cap.metadata[0].name

  # Cap's main data store (site keys, config, challenges, sessions, metrics, the
  # RSW modulus), not a cache: back it up and never evict.
  storage_class_name = "openebs-zfs-localpv-random"
  maxmemory_policy   = "noeviction"

  # Sized from 7-day usage: request ~ p95, limit ~ 1.5x peak.
  resources = {
    requests = { cpu = "50m" }
    limits   = { cpu = "2" }
  }
}
