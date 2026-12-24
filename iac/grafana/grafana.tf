locals {
  grafana_domain  = "grafana.${var.server_base_domain}"
  grafana_version = "13.1.13"
}

resource "kubernetes_manifest" "grafana_deployment" {
  manifest = {
    apiVersion = "grafana.integreatly.org/v1beta1"
    kind       = "Grafana"

    metadata = {
      name      = "grafana"
      namespace = kubernetes_namespace_v1.grafana.metadata[0].name

      labels = {
        dashboards = "grafana"
      }
    }

    spec = {
      version = local.grafana_version

      config = {
        log = {
          mode = "console"
        }

        server = {
          root_url = "https://${local.grafana_domain}"
        }

        users = {
          viewers_can_edit = "true"
        }

        auth = {
          disable_login_form = "false"
        }

        sentry = {
          dsn         = local.sentry_dsn
          environment = "production"
        }

        "auth.generic_oauth" = {
          enabled                    = "true"
          name                       = "Keycloak"
          allow_sign_up              = "true"
          client_id                  = keycloak_openid_client.grafana.client_id
          client_secret              = random_password.keycloak_client_secret.result
          scopes                     = "openid"
          email_attribute_path       = "email"
          login_attribute_path       = "preferred_username"
          name_attribute_path        = "full_name"
          groups_attribute_path      = "groups"
          auth_url                   = data.terraform_remote_state.keycloak.outputs.keycloak_auth_url
          token_url                  = data.terraform_remote_state.keycloak.outputs.keycloak_token_url
          api_url                    = data.terraform_remote_state.keycloak.outputs.keycloak_api_url
          role_attribute_path        = "contains(roles[*], '${keycloak_role.grafana_admin.name}') && 'GrafanaAdmin'"
          auto_login                 = "true"
          allow_assign_grafana_admin = "true"
        }

        "unified_alerting" = {
          rule_version_record_limit = 5
        }

        database = {
          type     = "postgres"
          host     = "${module.db.host}:5432"
          name     = module.db.database
          user     = module.db.username
          password = module.db.password
        }
      }

      deployment = {
        metadata = {
          labels = {
            "velero.io/exclude-from-backup" = "true"
          }
        }

        spec = {
          template = {
            metadata = {
              labels = {
                "velero.io/exclude-from-backup" = "true"
              }
            }

            # Requests ~ 7-day p95, limits ~ 1.5x the 30-day peak.
            spec = {
              containers = [{
                name = "grafana"
                # The operator only sets a readinessProbe. TCP, because
                # /api/health also fails when the database is down.
                livenessProbe = {
                  tcpSocket           = { port = 3000 }
                  initialDelaySeconds = 60
                  periodSeconds       = 10
                  timeoutSeconds      = 5
                  failureThreshold    = 6
                }
                # Keep serving while Traefik drops this pod from its endpoints.
                lifecycle = {
                  preStop = {
                    exec = {
                      command = ["sleep", "5"]
                    }
                  }
                }
                resources = {
                  requests = { cpu = "200m", memory = "256Mi" }
                  limits   = { cpu = "1", memory = "1Gi" }
                }
              }]
            }
          }
        }
      }

      service = {
        metadata = {
          labels = {
            "velero.io/exclude-from-backup" = "true"
          }
        }
      }
    }
  }

  wait {
    fields = {
      "status.stage"       = "complete"
      "status.stageStatus" = "success"
      "status.version"     = local.grafana_version
    }
  }
}

module "grafana_ingress" {
  source = "../modules/ingress"

  name      = "grafana"
  namespace = kubernetes_namespace_v1.grafana.metadata[0].name
  domain    = local.grafana_domain

  target_port = 3000

  existing_service_name      = "${kubernetes_manifest.grafana_deployment.manifest.metadata.name}-service"
  existing_service_namespace = kubernetes_manifest.grafana_deployment.manifest.metadata.namespace

  homepage = {
    name        = "Grafana"
    group       = "Observability"
    description = "Dashboards, logs, traces and alerts"
    icon        = "grafana.png"
  }
}
