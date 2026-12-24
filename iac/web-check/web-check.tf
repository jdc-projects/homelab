locals {
  web_check_domain = "web-check.${var.server_base_domain}"
}

resource "kubernetes_config_map_v1" "web_check_env" {
  metadata {
    name      = "web-check-env"
    namespace = kubernetes_namespace_v1.web_check.metadata[0].name
  }

  data = {
    PORT        = "3000"
    TRUST_PROXY = "1"

    # Per-check API timeout (ms). The default 40s is too tight for the
    # Chromium-backed checks (tech-stack, screenshot, trackers) on heavy sites.
    PUBLIC_API_TIMEOUT_LIMIT = "90000"
  }
}

resource "kubernetes_deployment_v1" "web_check" {
  metadata {
    name      = "web-check"
    namespace = kubernetes_namespace_v1.web_check.metadata[0].name
  }

  # The pod template annotation asks the opentelemetry-operator webhook to
  # inject the Node.js SDK; that injection only happens if the
  # kubernetes_manifest.web_check_instrumentation CR already exists in the
  # namespace when the pod is admitted. Without this dependency, OpenTofu can
  # apply the annotation (triggering a rollout) before the CR is created,
  # leaving the new pod un-instrumented. Order the CR first so the webhook
  # sees it on admission.
  depends_on = [kubernetes_manifest.web_check_instrumentation]

  spec {
    replicas = 1

    selector {
      match_labels = {
        app = "web-check"
      }
    }

    template {
      metadata {
        labels = {
          app = "web-check"
        }

        # Tell the opentelemetry-operator webhook to inject the Node.js
        # auto-instrumentation SDK (defined by
        # kubernetes_manifest.web_check_instrumentation). Injected on pod
        # creation, so changes here trigger a rolling restart.
        annotations = {
          # Rolls the pod when its config changes: the new pod has to be ready
          # before the old one goes (replace_triggered_by deleted it first).
          "checksum/config"                                = nonsensitive(sha256(jsonencode(kubernetes_config_map_v1.web_check_env.data)))
          "instrumentation.opentelemetry.io/inject-nodejs" = "true"
        }
      }

      spec {
        container {
          image = "lissy93/web-check:2.4.10"
          name  = "web-check"

          env_from {
            config_map_ref {
              name = kubernetes_config_map_v1.web_check_env.metadata[0].name
            }
          }

          port {
            container_port = 3000
            name           = "http"
          }

          # Holds the other two probes off until the app is up (max 120s).
          startup_probe {
            http_get {
              path = "/"
              port = 3000
            }

            period_seconds    = 2
            timeout_seconds   = 2
            failure_threshold = 60
          }

          liveness_probe {
            http_get {
              path = "/"
              port = 3000
            }

            # Generous: a full scan runs several headless Chromiums at once and
            # can briefly starve the event loop; don't kill the pod mid-scan.
            period_seconds    = 10
            timeout_seconds   = 10
            failure_threshold = 6
          }

          readiness_probe {
            http_get {
              path = "/"
              port = 3000
            }

            period_seconds    = 5
            timeout_seconds   = 3
            failure_threshold = 3
          }

          # Keep serving while Traefik drops this pod from its endpoints.
          lifecycle {
            pre_stop {
              exec {
                command = ["sleep", "5"]
              }
            }
          }

          resources {
            requests = {
              cpu    = "750m"
              memory = "192Mi"
            }

            # Each scan launches several Chromium instances in parallel; a
            # 1-CPU limit throttled them into timeouts.
            limits = {
              cpu    = "4"
              memory = "2Gi"
            }
          }
        }
      }
    }
  }
}

module "web_check_ingress" {
  source = "../modules/ingress"

  name      = "web-check"
  namespace = kubernetes_namespace_v1.web_check.metadata[0].name
  domain    = local.web_check_domain

  target_port = 3000

  auth_mode = "oidc-interactive"

  selector = {
    app = "web-check"
  }

  homepage = {
    name        = "Web-Check"
    group       = "Apps"
    description = "Website analysis"
    icon        = "web-check.png"
  }
}
