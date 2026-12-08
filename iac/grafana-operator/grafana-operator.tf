resource "helm_release" "grafana_operator" {
  name      = "grafana-operator"
  namespace = kubernetes_namespace.grafana_operator.metadata[0].name

  repository = "oci://ghcr.io/grafana/helm-charts"
  chart      = "grafana-operator"
  version    = "5.26.0"

  set = [
    {
      name  = "crds.immutable"
      value = "false"
    },
    {
      name  = "serviceMonitor.enabled"
      value = "true"
    },
  ]

  timeout = 300
}
