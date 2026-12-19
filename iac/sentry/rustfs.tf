module "rustfs" {
  source = "../modules/rustfs"

  namespace = local.ns
  buckets   = ["sentry"]

  # Backed up by velero: it holds Sentry's file store (source maps, debug files,
  # attachments, avatars), which nothing regenerates after a restore.
  size     = "20Gi"
  pvc_name = "rustfs-data"

  # Requests ~ 7-day p95; the 2-core limit stays for ingest bursts, memory limit ~
  # 1.5x the 30-day peak.
  resources = {
    requests = { cpu = "10m", memory = "32Mi" }
    limits   = { cpu = "2", memory = "512Mi" }
  }
}
