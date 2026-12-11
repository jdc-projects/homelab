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
    OPENLDAP_ADMIN_PASSWORD        = random_password.openldap_admin_password.result
    OPENLDAP_CONFIG_ADMIN_PASSWORD = random_password.openldap_config_admin_password.result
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
      }

      spec {
        init_container {
          image = "alpine:3.24.1"
          name  = "openldap-init-dirs"

          command = [
            "sh",
            "-c",
            <<-EOF
              set -eu
              mkdir -p /mnt/openldap/osixia/slapd.d /mnt/openldap/osixia/openldap-data /mnt/openldap/osixia/openldap-backups
              if [ -f /mnt/openldap/data/data.mdb ] && [ -d /mnt/openldap/slapd.d/cn=config ] && [ ! -f /mnt/openldap/osixia/openldap-backups/.migrated-from-bitnami ]; then
                echo "Bitnami data detected without migration marker; preparing clean one-time migration."
                find /mnt/openldap/osixia/slapd.d -mindepth 1 -maxdepth 1 ! -name "lost+found" -exec rm -rf {} +
                find /mnt/openldap/osixia/openldap-data -mindepth 1 -maxdepth 1 ! -name "lost+found" -exec rm -rf {} +
                touch /migration/need-migrate
              else
                echo "No Bitnami migration needed."
              fi
              chown -R 911:911 /mnt/openldap/osixia
              chmod 1777 /migration
            EOF
          ]

          security_context {
            run_as_user = 0
          }

          volume_mount {
            mount_path = "/mnt/openldap"
            name       = "openldap-data"
          }

          volume_mount {
            mount_path = "/migration"
            name       = "migration"
          }
        }

        init_container {
          image = "ghcr.io/open-bitnami/containers/openldap:2.6.10"
          name  = "openldap-migrate-export"

          command = [
            "sh",
            "-c",
            <<-EOF
              set -eu
              if [ ! -f /migration/need-migrate ]; then
                echo "No migration flagged; skipping Bitnami export."
                exit 0
              fi
              echo "Exporting Bitnami OpenLDAP data for dc=idm,dc=homelab..."
              /opt/bitnami/openldap/sbin/slapcat -F /bitnami/openldap/slapd.d -b "dc=idm,dc=homelab" > /migration/bitnami-migration-data.ldif
              grep -q "^dn: dc=idm,dc=homelab$" /migration/bitnami-migration-data.ldif
              echo "Exported $(grep -c '^dn: ' /migration/bitnami-migration-data.ldif) entries."
            EOF
          ]

          security_context {
            run_as_user = 1001
          }

          volume_mount {
            mount_path = "/bitnami/openldap"
            name       = "openldap-data"
          }

          volume_mount {
            mount_path = "/migration"
            name       = "migration"
          }
        }

        init_container {
          image = "osixia/openldap:2.6.15"
          name  = "openldap-bootstrap"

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
              OPENLDAP_BOOTSTRAP_DATA_ROOT_PASSWORD_HASHED="$(printf '%s' "$OPENLDAP_ADMIN_PASSWORD" | container run -- openldap-ctl password hash --stdin)"
              OPENLDAP_BOOTSTRAP_CONFIG_ROOT_PASSWORD_HASHED="$(printf '%s' "$OPENLDAP_CONFIG_ADMIN_PASSWORD" | container run -- openldap-ctl password hash --stdin)"
              export OPENLDAP_BOOTSTRAP_DATA_ROOT_PASSWORD_HASHED OPENLDAP_BOOTSTRAP_CONFIG_ROOT_PASSWORD_HASHED
              container --skip-process
              if [ -f /migration/bitnami-migration-data.ldif ]; then
                echo "Restoring exported Bitnami data into osixia DB 1..."
                gzip -c /migration/bitnami-migration-data.ldif > /var/lib/openldap/openldap-backups/bitnami-migration-data.gz
                container run -- openldap-ctl restore bitnami-migration --data --force
                container run -- slapcat -F /etc/openldap/slapd.d -n 1 | grep -q "^dn: dc=idm,dc=homelab$"
                echo "Restored $(container run -- slapcat -F /etc/openldap/slapd.d -n 1 | grep -c '^dn: ') entries."
                touch /var/lib/openldap/openldap-backups/.migrated-from-bitnami
              fi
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

          volume_mount {
            mount_path = "/migration"
            name       = "migration"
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

          readiness_probe {
            tcp_socket {
              port = 3890
            }

            initial_delay_seconds = 5
            period_seconds        = 10
          }

          liveness_probe {
            tcp_socket {
              port = 3890
            }

            initial_delay_seconds = 15
            period_seconds        = 20
          }

          resources {
            requests = {
              cpu    = "200m"
              memory = "256Mi"
            }

            limits = {
              cpu    = "500m"
              memory = "512Mi"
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

        volume {
          name = "migration"

          empty_dir {}
        }
      }
    }
  }

  lifecycle {
    replace_triggered_by = [
      kubernetes_config_map.openldap_env,
      kubernetes_secret.openldap_env,
      kubernetes_config_map.openldap_custom_ldifs,
      kubernetes_config_map.openldap_custom_config
    ]
  }
}
