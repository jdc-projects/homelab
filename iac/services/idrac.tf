resource "kubernetes_namespace_v1" "idrac" {
  metadata {
    name = "idrac"
  }
}

resource "kubernetes_secret_v1" "idrac_fan_controller_env" {
  metadata {
    name      = "idrac-fan-controller-access"
    namespace = kubernetes_namespace_v1.idrac.metadata[0].name
  }

  data = {
    IDRAC_USERNAME = var.idrac_username
    IDRAC_PASSWORD = var.idrac_password
  }
}

resource "kubernetes_config_map_v1" "idrac_fan_controller_env" {
  metadata {
    name      = "idrac-fan-controller-access"
    namespace = kubernetes_namespace_v1.idrac.metadata[0].name
  }

  data = {
    IDRAC_HOST                                                  = "192.168.100.180"
    FAN_SPEED                                                   = "5"
    CPU_TEMPERATURE_THRESHOLD                                   = "60"
    CHECK_INTERVAL                                              = "60"
    DISABLE_THIRD_PARTY_PCIE_CARD_DELL_DEFAULT_COOLING_RESPONSE = "false"

    # It exits (and restarts) after this long without reaching the iDRAC. The
    # default, 60s, is a single check at our interval, so one blip would do it.
    MAXIMUM_IPMI_UNREACHABLE_DURATION = "5m"
  }
}

resource "kubernetes_deployment_v1" "idrac_fan_controller_deployment" {
  metadata {
    name      = "idrac-fan-controller"
    namespace = kubernetes_namespace_v1.idrac.metadata[0].name
  }

  spec {
    replicas = 1

    # On exit it hands the fans back to Dell's default profile, so the old pod
    # has to be gone before the new one takes over.
    strategy {
      type = "Recreate"
    }

    selector {
      match_labels = {
        app = "idrac-fan-controller"
      }
    }

    template {
      metadata {
        labels = {
          app = "idrac-fan-controller"
        }

        # Restarts the pod when its config changes.
        annotations = {
          "checksum/config" = nonsensitive(sha256(jsonencode([kubernetes_secret_v1.idrac_fan_controller_env.data, kubernetes_config_map_v1.idrac_fan_controller_env.data])))
        }
      }

      spec {
        container {
          # No probes: the image's healthcheck.sh only tests that the iDRAC answers,
          # and restarting this pod doesn't fix an unreachable iDRAC.
          # open issue for versioning on image tag: https://github.com/tigerblue77/Dell_iDRAC_fan_controller_Docker/issues/77
          image = "ghcr.io/tigerblue77/dell_idrac_fan_controller:v1.117"
          name  = "idrac-fan-controller"

          env_from {
            secret_ref {
              name = kubernetes_secret_v1.idrac_fan_controller_env.metadata[0].name
            }
          }

          env_from {
            config_map_ref {
              name = kubernetes_config_map_v1.idrac_fan_controller_env.metadata[0].name
            }
          }

          resources {
            requests = {
              cpu    = "20m"
              memory = "16Mi"
            }

            limits = {
              cpu    = "750m"
              memory = "128Mi"
            }
          }
        }
      }
    }
  }
}

module "idrac_ingress" {
  source = "../modules/ingress"

  name        = "idrac"
  namespace   = kubernetes_namespace_v1.idrac.metadata[0].name
  domain      = "idrac.${var.server_base_domain}"
  target_port = 443

  external_name = "192.168.100.180"

  is_scheme_http = false

  auth_mode           = "oidc-interactive"
  keycloak_auth_realm = "master"

  homepage = {
    name        = "iDRAC"
    group       = "Hardware"
    description = "Server management"
    icon        = "idrac.png"
  }
}
