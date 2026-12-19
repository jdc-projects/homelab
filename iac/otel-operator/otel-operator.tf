resource "helm_release" "otel_operator" {
  name = "opentelemetry-operator"

  repository = "https://open-telemetry.github.io/opentelemetry-helm-charts"
  chart      = "opentelemetry-operator"
  # Keep in step with the collector image in iac/otel-collector: the operator
  # rewrites OpenTelemetryCollector config up to its own target collector
  # version (versions.txt), and 0.165.0 targets collector 0.165.0.
  version = "0.131.0"

  namespace = kubernetes_namespace_v1.otel.metadata[0].name

  timeout = 300

  set = [
    # Operator + CRDs (OpenTelemetryCollector, Instrumentation, OpAMPBridge).
    {
      name  = "crds.create"
      value = "true"
    },
    # Webhook certs issued by the already-deployed cert-manager (chart spins up
    # its own self-signed Issuer when issuerRef is empty).
    {
      name  = "admissionWebhooks.certManager.enabled"
      value = "true"
    },
    # Self-monitoring: scraped by the cluster-wide select-all Prometheus.
    {
      name  = "manager.serviceMonitor.enabled"
      value = "true"
    },
  ]

  # Requests ~ 7-day p95, limits ~ 1.5x the 30-day peak.
  values = [
    yamlencode({
      manager = {
        resources = {
          requests = { cpu = "10m", memory = "96Mi" }
          limits   = { cpu = "200m", memory = "192Mi" }
        }
      }
    }),
  ]
}
