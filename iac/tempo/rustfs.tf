# Tempo's object storage, inside the cluster only.
module "rustfs" {
  source = "../modules/rustfs"

  namespace = kubernetes_namespace_v1.tempo.metadata[0].name
  buckets   = ["tempo-traces"]

  # Traces are disposable.
  size               = "10Gi"
  storage_class_name = "openebs-zfs-localpv-random-no-backup"

  # Ingesters flush trace blocks in short CPU bursts well above the ~70m average:
  # 1000m still throttled ~37%. Requests are the 7-day p95; the memory limit is
  # ~1.5x the 30-day peak.
  resources = {
    requests = { cpu = "20m", memory = "64Mi" }
    limits   = { cpu = "2", memory = "768Mi" }
  }
}
