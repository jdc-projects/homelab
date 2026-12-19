locals {
  # The chart requires a name for both whenever object storage is used; nothing
  # writes rules here, but the ruler is part of the monolithic target.
  loki_rustfs_bucket_chunks = "loki-chunks"
  loki_rustfs_bucket_ruler  = "loki-ruler"
}

# Object storage for Loki (loki.tf), inside the cluster only.
module "loki_rustfs" {
  source = "../modules/rustfs"

  namespace = kubernetes_namespace_v1.loki.metadata[0].name
  buckets   = [local.loki_rustfs_bucket_chunks, local.loki_rustfs_bucket_ruler]

  size               = "50Gi"
  storage_class_name = "openebs-zfs-localpv-random-no-backup"

  # Ingest flushes in bursts, so the CPU limit is high while the request stays at
  # the observed p95. Memory from the 7-day p95 / 30-day peak (~86Mi).
  resources = {
    requests = { cpu = "100m", memory = "96Mi" }
    limits   = { cpu = "2", memory = "192Mi" }
  }
}
