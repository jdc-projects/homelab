# When a system log table's definition changes (a new TTL here, or new columns
# after a ClickHouse upgrade), ClickHouse renames the existing table to
# <name>_0, _1, ... and starts a fresh one. The renamed copy keeps its old
# definition, so one without a TTL would hold its disk space forever. This Job
# drops those copies.
#
# It only ever drops numbered copies of local.clickhouse_bounded_log_tables in
# the "system" database, and only once every live table has the new TTL, i.e.
# ClickHouse has restarted on the new config. The finished Job is removed after
# a day, so the next deploy runs it again and catches later renames.
locals {
  clickhouse_log_tables_sql = join(", ", [for t in local.clickhouse_bounded_log_tables : "'${t}'"])
}

resource "kubernetes_job_v1" "clickhouse_log_cleanup" {
  metadata {
    # Hashed so that a config change always gets a new run.
    name      = "clickhouse-log-cleanup-${substr(sha256(local.sentry_system_logs_xml), 0, 8)}"
    namespace = local.ns
  }

  spec {
    template {
      metadata {}

      spec {
        restart_policy       = "OnFailure"
        service_account_name = kubernetes_service_account_v1.clickhouse_provision.metadata[0].name

        container {
          image = local.kubectl_image
          name  = "clickhouse-log-cleanup"

          command = [
            "/bin/sh",
            "-c",
            <<-EOT
              set -eu

              ch() {
                pod="$$(kubectl -n "${local.ns}" get pods -l "clickhouse.altinity.com/chi=sentry-ch" -o jsonpath='{.items[0].metadata.name}')" &&
                  kubectl -n "${local.ns}" exec "$$pod" -- \
                    clickhouse-client --user default --password "" --query "$$1"
              }

              # FLUSH LOGS makes ClickHouse create (or rename and recreate)
              # every log table now, rather than when it next has rows to write.
              live_tables() {
                ch "SYSTEM FLUSH LOGS" &&
                  ch "SELECT count() FROM system.tables WHERE database = 'system' AND name IN (${local.clickhouse_log_tables_sql}) AND engine_full LIKE '%toIntervalDay(${local.clickhouse_log_retention_days})%'"
              }

              # Errors are expected while the operator restarts the pod.
              tries=0
              until [ "$$(live_tables || true)" = "${length(local.clickhouse_bounded_log_tables)}" ]; do
                tries=$$((tries + 1))
                if [ "$$tries" -ge 90 ]; then
                  echo "log tables never picked up the new TTL; dropping nothing" >&2
                  exit 1
                fi
                echo "waiting for ClickHouse to apply the log TTLs..."
                sleep 5
              done

              old_tables="$$(ch "SELECT name FROM system.tables WHERE database = 'system' AND match(name, '^(${join("|", local.clickhouse_bounded_log_tables)})_[0-9]+\$')")"
              for table in $$old_tables; do
                echo "dropping system.$$table"
                ch "DROP TABLE IF EXISTS system.$$table SYNC"
              done
              echo "done"
            EOT
          ]
        }
      }
    }

    backoff_limit              = 1
    ttl_seconds_after_finished = 86400
  }

  wait_for_completion = true

  timeouts {
    create = "20m"
    update = "20m"
  }

  depends_on = [
    kubernetes_manifest.sentry_clickhouse,
    kubernetes_role_binding_v1.clickhouse_provision,
  ]
}
