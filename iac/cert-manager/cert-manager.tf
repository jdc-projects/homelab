resource "helm_release" "cert_manager" {
  name = "cert-manager"

  repository = "https://charts.jetstack.io"
  chart      = "cert-manager"
  version    = "v1.20.3"

  namespace = kubernetes_namespace_v1.cert_manager.metadata[0].name

  timeout = 300

  set = [
    {
      name  = "crds.enabled"
      value = "true"
    },
    {
      name  = "prometheus.servicemonitor.enabled"
      value = "true"
    },
  ]

  # Requests ~ 7-day p95, limits ~ 1.5x the 30-day peak.
  values = [
    yamlencode({
      resources = {
        requests = { cpu = "10m", memory = "96Mi" }
        limits   = { cpu = "200m", memory = "192Mi" }
      }
      cainjector = {
        resources = {
          requests = { cpu = "10m", memory = "256Mi" }
          limits   = { cpu = "2", memory = "512Mi" }
        }
      }
      webhook = {
        resources = {
          requests = { cpu = "10m", memory = "48Mi" }
          limits   = { cpu = "200m", memory = "128Mi" }
        }
      }
    }),
  ]
}
