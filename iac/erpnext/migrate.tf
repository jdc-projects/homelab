# ERPNext keeps its database schema in step with its code with `bench migrate`,
# and nothing here ran it: not the image, whose entrypoint only links assets,
# and not the chart, whose migrate job is off by default and, when on, is
# created alongside the rollout rather than before or after it. That left it as
# a manual step after an image bump, and a site on new code with an old schema
# until someone remembered. In October 2026 that was several hours.
#
# So it is wired to the image pin in erpnext.tf. Changing erpnext_image_tag
# makes Tofu run this, in order:
#
#   1. kubernetes_job_v1.erpnext_migrate   maintenance mode on, then bench migrate
#   2. helm_release.erpnext             the rollout, onto a migrated schema
#   3. kubernetes_job_v1.erpnext_reopen    caches cleared, maintenance mode off
#
# The site shows its maintenance page from 1 until 3. Migrating before the
# rollout means the old code meets the new schema, briefly, which is the way
# round Frappe migrations are written for (they add far more than they change);
# the other order would have the new code meeting the old schema, which it is
# not. kubernetes_job_v1.configure_erpnext (post-install.tf) is replaced by the
# same change and re-applies this module's settings afterwards.
#
# If a step fails, the site stays in maintenance mode until it is re-run, so
# that nothing serves against a half-migrated schema. To look:
#   kubectl -n erpnext logs job/erpnext-migrate
# To give up and reopen on the old code:
#   kubectl -n erpnext exec deploy/erpnext-gunicorn -c gunicorn -- \
#     bench --site <site> set-maintenance-mode off
# The migration takes a database dump first, kept for a day beside the site:
#   sites/<site>/private/backups   (bench --site <site> restore <file>)

locals {
  erpnext_image = "${local.erpnext_image_repo}:${local.erpnext_image_tag}"
}

resource "terraform_data" "erpnext_upgrade_trigger" {
  # The site is in here so that renaming it re-runs the sequence too.
  input = {
    image = local.erpnext_image
    site  = local.erpnext_domain
  }
}

resource "kubernetes_job_v1" "erpnext_migrate" {
  metadata {
    name      = "erpnext-migrate"
    namespace = kubernetes_namespace_v1.erpnext.metadata[0].name
  }

  spec {
    backoff_limit           = 0
    active_deadline_seconds = 3600

    template {
      metadata {
        name = "erpnext-migrate"
      }

      spec {
        restart_policy = "Never"

        security_context {
          supplemental_groups = [1000]
        }

        container {
          name  = "migrate"
          image = local.erpnext_image

          command = [
            "/bin/bash",
            "-c",
            <<-EOT
              set -euo pipefail
              site="${local.erpnext_domain}"
              image="${local.erpnext_image}"
              cd /home/frappe/frappe-bench/sites

              if [ ! -d "$site" ]; then
                echo "No site $site yet, so there is nothing to migrate; the chart creates it."
                exit 0
              fi

              echo "==> $site: taking a database backup with $image"
              bench --site "$site" backup

              echo "==> $site: maintenance mode on, scheduler off"
              bench --site "$site" set-maintenance-mode on
              bench --site "$site" disable-scheduler

              echo "==> $site: bench migrate with $image"
              bench --site "$site" migrate

              echo "==> Migration done. $site stays in maintenance mode until the release has rolled out."
            EOT
          ]

          env {
            name  = "FRAPPE_STREAM_LOGGING"
            value = "1"
          }

          volume_mount {
            name       = "sites"
            mount_path = "/home/frappe/frappe-bench/sites"
          }

          volume_mount {
            name       = "logs"
            mount_path = "/home/frappe/frappe-bench/logs"
          }
        }

        volume {
          name = "sites"
          persistent_volume_claim {
            claim_name = kubernetes_persistent_volume_claim_v1.erpnext_sites.metadata[0].name
          }
        }

        volume {
          name = "logs"
          empty_dir {}
        }
      }
    }
  }

  wait_for_completion = true

  lifecycle {
    replace_triggered_by = [terraform_data.erpnext_upgrade_trigger]
  }

  timeouts {
    create = "75m"
  }

  # It reads the site's common_site_config.json for the database and Redis
  # hosts, so those have to exist; the site itself may not yet.
  depends_on = [
    kubernetes_persistent_volume_claim_v1.erpnext_sites,
    module.valkey,
    module.db,
  ]
}

resource "kubernetes_job_v1" "erpnext_reopen" {
  metadata {
    name      = "erpnext-reopen"
    namespace = kubernetes_namespace_v1.erpnext.metadata[0].name
  }

  spec {
    backoff_limit           = 0
    active_deadline_seconds = 600

    template {
      metadata {
        name = "erpnext-reopen"
      }

      spec {
        restart_policy = "Never"

        security_context {
          supplemental_groups = [1000]
        }

        container {
          name  = "reopen"
          image = local.erpnext_image

          command = [
            "/bin/bash",
            "-c",
            <<-EOT
              set -euo pipefail
              site="${local.erpnext_domain}"
              image="${local.erpnext_image}"
              cd /home/frappe/frappe-bench/sites

              if [ ! -d "$site" ]; then
                echo "No site $site, so there is nothing to reopen."
                exit 0
              fi

              echo "==> $site: clearing caches"
              bench --site "$site" clear-cache
              bench --site "$site" clear-website-cache

              echo "==> $site: scheduler on, maintenance mode off"
              bench --site "$site" enable-scheduler
              bench --site "$site" set-maintenance-mode off
              echo "==> $site is back up on $image"
            EOT
          ]

          env {
            name  = "FRAPPE_STREAM_LOGGING"
            value = "1"
          }

          volume_mount {
            name       = "sites"
            mount_path = "/home/frappe/frappe-bench/sites"
          }

          volume_mount {
            name       = "logs"
            mount_path = "/home/frappe/frappe-bench/logs"
          }
        }

        volume {
          name = "sites"
          persistent_volume_claim {
            claim_name = kubernetes_persistent_volume_claim_v1.erpnext_sites.metadata[0].name
          }
        }

        volume {
          name = "logs"
          empty_dir {}
        }
      }
    }
  }

  wait_for_completion = true

  lifecycle {
    replace_triggered_by = [terraform_data.erpnext_upgrade_trigger]
  }

  timeouts {
    create = "15m"
  }

  # After the rollout: this is what takes the maintenance page down.
  depends_on = [helm_release.erpnext]
}
