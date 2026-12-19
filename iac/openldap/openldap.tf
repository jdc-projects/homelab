resource "kubernetes_config_map" "openldap_env" {
  metadata {
    name      = "openldap-env"
    namespace = kubernetes_namespace.openldap.metadata[0].name
  }

  data = {
    OPENLDAP_URLS                   = "ldap://:3890 ldapi:///"
    OPENLDAP_DEBUG_LEVEL            = "256"
    OPENLDAP_BOOTSTRAP_ORGANIZATION = "Homelab IDM"
    OPENLDAP_BOOTSTRAP_SUFFIX       = "dc=idm,dc=homelab"
    OPENLDAP_BOOTSTRAP_DATA_ROOT_DN = "cn=${random_password.openldap_admin_username.result},dc=idm,dc=homelab"
    OPENLDAP_BOOTSTRAP_MEMBEROF     = "true"
    OPENLDAP_BOOTSTRAP_REFINT       = "true"
  }
}

resource "kubernetes_secret" "openldap_env" {
  metadata {
    name      = "openldap-env"
    namespace = kubernetes_namespace.openldap.metadata[0].name
  }

  data = {
    OPENLDAP_ADMIN_PASSWORD         = random_password.openldap_admin_password.result
    OPENLDAP_CONFIG_ADMIN_PASSWORD  = random_password.openldap_config_admin_password.result
    OPENLDAP_TEST_ADMIN_PASSWORD    = random_password.openldap_test_admin_password.result
    OPENLDAP_TEST_USER_PASSWORD     = random_password.openldap_test_user_password.result
    OPENLDAP_TEST_GUEST_PASSWORD    = random_password.openldap_test_guest_password.result
    OPENLDAP_TEST_DISABLED_PASSWORD = random_password.openldap_test_disabled_password.result
  }
}

resource "kubernetes_deployment" "openldap" {
  metadata {
    name      = "openldap"
    namespace = kubernetes_namespace.openldap.metadata[0].name
  }

  spec {
    replicas = 1

    strategy {
      type = "Recreate"
    }

    selector {
      match_labels = {
        app = "openldap"
      }
    }

    template {
      metadata {
        labels = {
          app = "openldap"
        }

        # Restarts the pod when its config changes.
        annotations = {
          "checksum/config" = nonsensitive(sha256(jsonencode([kubernetes_config_map.openldap_env.data, kubernetes_secret.openldap_env.data, kubernetes_config_map.openldap_custom_ldifs.data, kubernetes_config_map.openldap_custom_config.data])))
        }
      }

      spec {
        init_container {
          image = "alpine:3.24.1"
          name  = "openldap-init-dirs"

          resources {
            requests = {
              cpu    = "10m"
              memory = "32Mi"
            }

            limits = {
              cpu    = "500m"
              memory = "256Mi"
            }
          }

          command = [
            "sh",
            "-c",
            <<-EOF
              set -eu
              mkdir -p /mnt/openldap/osixia/slapd.d /mnt/openldap/osixia/openldap-data /mnt/openldap/osixia/openldap-backups
              chown -R 911:911 /mnt/openldap/osixia
            EOF
          ]

          security_context {
            run_as_user = 0
          }

          volume_mount {
            mount_path = "/mnt/openldap"
            name       = "openldap-data"
          }
        }

        init_container {
          image = "osixia/openldap:2.6.15"
          name  = "openldap-bootstrap"

          resources {
            requests = {
              cpu    = "10m"
              memory = "32Mi"
            }

            limits = {
              cpu    = "500m"
              memory = "256Mi"
            }
          }

          command = [
            "sh",
            "-c",
            <<-EOF
              set -eu
              if [ -n "$(find /etc/openldap/slapd.d -mindepth 1 -maxdepth 1 ! -name 'lost+found' ! -name '.*')" ] || \
                 [ -n "$(find /var/lib/openldap/openldap-data -mindepth 1 -maxdepth 1 ! -name 'lost+found' ! -name '.*')" ]; then
                echo "Existing osixia data detected; skipping bootstrap."
                exit 0
              fi
              hash_pw() {
                printf '%s' "$1" | container run -- openldap-ctl password hash --stdin
              }
              OPENLDAP_BOOTSTRAP_DATA_ROOT_PASSWORD_HASHED="$(hash_pw "$OPENLDAP_ADMIN_PASSWORD")"
              OPENLDAP_BOOTSTRAP_CONFIG_ROOT_PASSWORD_HASHED="$(hash_pw "$OPENLDAP_CONFIG_ADMIN_PASSWORD")"
              OPENLDAP_SEED_ADMIN_PASSWORD_HASHED="$(hash_pw "$OPENLDAP_ADMIN_PASSWORD")"
              OPENLDAP_SEED_TEST_ADMIN_PASSWORD_HASHED="$(hash_pw "$OPENLDAP_TEST_ADMIN_PASSWORD")"
              OPENLDAP_SEED_TEST_USER_PASSWORD_HASHED="$(hash_pw "$OPENLDAP_TEST_USER_PASSWORD")"
              OPENLDAP_SEED_TEST_GUEST_PASSWORD_HASHED="$(hash_pw "$OPENLDAP_TEST_GUEST_PASSWORD")"
              OPENLDAP_SEED_TEST_DISABLED_PASSWORD_HASHED="$(hash_pw "$OPENLDAP_TEST_DISABLED_PASSWORD")"
              export OPENLDAP_BOOTSTRAP_DATA_ROOT_PASSWORD_HASHED OPENLDAP_BOOTSTRAP_CONFIG_ROOT_PASSWORD_HASHED \
                     OPENLDAP_SEED_ADMIN_PASSWORD_HASHED OPENLDAP_SEED_TEST_ADMIN_PASSWORD_HASHED \
                     OPENLDAP_SEED_TEST_USER_PASSWORD_HASHED OPENLDAP_SEED_TEST_GUEST_PASSWORD_HASHED \
                     OPENLDAP_SEED_TEST_DISABLED_PASSWORD_HASHED
              container --skip-process
            EOF
          ]

          env_from {
            config_map_ref {
              name = kubernetes_config_map.openldap_env.metadata[0].name
            }
          }

          env_from {
            secret_ref {
              name = kubernetes_secret.openldap_env.metadata[0].name
            }
          }

          volume_mount {
            mount_path = "/container/services/openldap-bootstrap/assets/ldif/config/custom"
            name       = "custom-config"
            read_only  = true
          }

          volume_mount {
            mount_path = "/container/services/openldap-bootstrap/assets/ldif/data/custom"
            name       = "custom-ldifs"
            read_only  = true
          }

          volume_mount {
            mount_path = "/etc/openldap/slapd.d"
            name       = "openldap-data"
            sub_path   = "osixia/slapd.d"
          }

          volume_mount {
            mount_path = "/var/lib/openldap/openldap-data"
            name       = "openldap-data"
            sub_path   = "osixia/openldap-data"
          }

          volume_mount {
            mount_path = "/var/lib/openldap/openldap-backups"
            name       = "openldap-data"
            sub_path   = "osixia/openldap-backups"
          }
        }

        container {
          image = "osixia/openldap:2.6.15"
          name  = "openldap"

          port {
            container_port = 3890
            name           = "ldap"
          }

          env_from {
            config_map_ref {
              name = kubernetes_config_map.openldap_env.metadata[0].name
            }
          }

          volume_mount {
            mount_path = "/etc/openldap/slapd.d"
            name       = "openldap-data"
            sub_path   = "osixia/slapd.d"
          }

          volume_mount {
            mount_path = "/var/lib/openldap/openldap-data"
            name       = "openldap-data"
            sub_path   = "osixia/openldap-data"
          }

          volume_mount {
            mount_path = "/var/lib/openldap/openldap-backups"
            name       = "openldap-data"
            sub_path   = "osixia/openldap-backups"
          }

          # Recreate means every second before ready is LDAP downtime, so poll
          # fast while starting.
          startup_probe {
            tcp_socket {
              port = 3890
            }

            period_seconds    = 1
            failure_threshold = 60
          }

          readiness_probe {
            tcp_socket {
              port = 3890
            }

            period_seconds = 5
          }

          liveness_probe {
            tcp_socket {
              port = 3890
            }

            period_seconds = 20
          }

          resources {
            requests = {
              cpu    = "25m"
              memory = "32Mi"
            }

            limits = {
              cpu    = "500m"
              memory = "128Mi"
            }
          }
        }

        volume {
          name = "custom-config"

          config_map {
            name = kubernetes_config_map.openldap_custom_config.metadata[0].name
          }
        }

        volume {
          name = "custom-ldifs"

          config_map {
            name = kubernetes_config_map.openldap_custom_ldifs.metadata[0].name
          }
        }

        volume {
          name = "openldap-data"

          persistent_volume_claim {
            claim_name = kubernetes_persistent_volume_claim.openldap.metadata[0].name
          }
        }
      }
    }
  }
}
