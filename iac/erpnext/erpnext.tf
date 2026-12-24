locals {
  erpnext_domain     = "erpnext.${var.server_base_domain}"
  erpnext_image_repo = "ghcr.io/jdc-projects/erpnext-extended"

  # These two change together: the chart has to be the one that ships the
  # version the image is built on, and the image is built in
  # jdc-projects/erpnext-extended before it is bumped here. The tag is
  # erpnext-<ERPNext version>-oidc-<frappe-oidc-extended version>.
  #
  # Bumping the image runs the database migration first, then the rollout, then
  # reopens the site: see migrate.tf.
  erpnext_chart_version = "8.0.98"
  erpnext_image_tag     = "erpnext-v16.64.1-oidc-v0.4.0"

  # Change to restart the queue workers. They only add themselves to Frappe's
  # worker list at startup, so losing Valkey's data leaves that list empty (jobs
  # still run) until they restart.
  workers_restarted_at = "2026-12-20T11:00:00Z"

  blocked_modules = [
    "Stock",
    "Manufacturing",
    "Subcontracting",
    "Quality Management",
    "EDI",
    "Telephony",
    "ERPNext Integrations",
    "Regional",
    "Geo",
    "Maintenance",
    "Portal",
    "Bulk Transaction",
    "Website",
    "Utilities",
  ]
}

resource "helm_release" "erpnext" {
  name      = "erpnext"
  namespace = kubernetes_namespace_v1.erpnext.metadata[0].name

  repository = "https://helm.erpnext.com"
  chart      = "erpnext"
  version    = local.erpnext_chart_version

  timeout       = 600
  wait_for_jobs = true

  # The pod-template annotation asks the opentelemetry-operator webhook to
  # inject the Python auto-instrumentation SDK; that injection only happens if
  # the kubernetes_manifest.erpnext_instrumentation CR already exists in the
  # namespace when the pod is admitted. Without this dependency, OpenTofu can
  # apply the annotation (triggering a helm upgrade + rollout) before the CR is
  # created, leaving the new pod un-instrumented. Order the CR first so the
  # webhook sees it on admission.
  #
  # The migration goes first too, so that the new code rolls out onto a schema
  # it has already migrated to (migrate.tf).
  depends_on = [
    kubernetes_manifest.erpnext_instrumentation,
    kubernetes_job_v1.erpnext_migrate,
  ]

  postrender = {
    binary_path = "${path.module}/postrender.sh"
    # Ignored by the script: the provider only compares this block, so without
    # the hash an edit to the script would never be rolled out.
    args = [filesha256("${path.module}/postrender.sh")]
  }

  values = [
    <<-EOT
      image:
        repository: "${local.erpnext_image_repo}"
        tag: "${local.erpnext_image_tag}"

      dbHost: "${module.db.host}"
      dbPort: 3306
      dbRootUser: "root"
      dbExistingSecret: "${module.db.root_password_secret_name}"
      dbExistingSecretPasswordKey: "password"

      externalRedis:
        cache: "${module.valkey.url}"
        queue: "${module.valkey.url}"

      mariadb-sts:
        enabled: false
      mariadb-subchart:
        enabled: false
      mariadb:
        enabled: false
      postgresql:
        enabled: false
      postgresql-subchart:
        enabled: false
      valkey-cache:
        enabled: false
      valkey-queue:
        enabled: false
      redis-cache:
        enabled: false
      redis-queue:
        enabled: false
      dragonfly-cache:
        enabled: false
      dragonfly-queue:
        enabled: false

      jobs:
        # The chart's own commands plus the two webserver settings: the v16.64
        # image won't start socketio without them, and the chart (8.0.98) doesn't
        # write them yet. Drop this once it does.
        configure:
          args:
            - |
              set -e
              ls -1 apps > sites/apps.txt
              [ -f sites/common_site_config.json ] || echo "{}" > sites/common_site_config.json
              bench set-config -gp db_port "$DB_PORT"
              bench set-config -g db_host "$DB_HOST"
              bench set-config -g redis_cache "$REDIS_CACHE"
              bench set-config -g redis_queue "$REDIS_QUEUE"
              bench set-config -g redis_socketio "$REDIS_QUEUE"
              bench set-config -gp socketio_port "$SOCKETIO_PORT"
              bench set-config -g webserver_host erpnext-gunicorn
              bench set-config -gp webserver_port 8000
        createSite:
          enabled: true
          siteName: "${local.erpnext_domain}"
          adminExistingSecret: "${kubernetes_secret_v1.erpnext_admin_password.metadata[0].name}"
          adminExistingSecretKey: "password"
          installApps:
            - "erpnext"
          dbType: "mariadb"

      persistence:
        worker:
          existingClaim: "${kubernetes_persistent_volume_claim_v1.erpnext_sites.metadata[0].name}"

      worker:
        gunicorn:
          envVars:
            - name: FRAPPE_STREAM_LOGGING
              value: "1"
            - name: SENTRY_DSN
              value: "${local.sentry_dsn}"
          # Tells the opentelemetry-operator webhook to inject the Python
          # auto-instrumentation SDK (defined by
          # kubernetes_manifest.erpnext_instrumentation). Injected on pod
          # creation, so changes here trigger a rolling restart of the
          # gunicorn (HTTP-serving) deployment.
          podAnnotations:
            "instrumentation.opentelemetry.io/inject-python": "true"
        # All Frappe Python workers (scheduler + the three RQ queue workers)
        # share one namespace-wide Instrumentation CR (see instrumentation.tf);
        # this annotation per pod-template tells the opentelemetry-operator
        # webhook to inject the Python SDK on each. Rollout on annotation change.
        scheduler:
          envVars:
            - name: FRAPPE_STREAM_LOGGING
              value: "1"
            - name: SENTRY_DSN
              value: "${local.sentry_dsn}"
          podAnnotations:
            "instrumentation.opentelemetry.io/inject-python": "true"
        default:
          envVars:
            - name: FRAPPE_STREAM_LOGGING
              value: "1"
            - name: SENTRY_DSN
              value: "${local.sentry_dsn}"
          podAnnotations:
            "instrumentation.opentelemetry.io/inject-python": "true"
            "kubectl.kubernetes.io/restartedAt": "${local.workers_restarted_at}"
        long:
          envVars:
            - name: FRAPPE_STREAM_LOGGING
              value: "1"
            - name: SENTRY_DSN
              value: "${local.sentry_dsn}"
          podAnnotations:
            "instrumentation.opentelemetry.io/inject-python": "true"
            "kubectl.kubernetes.io/restartedAt": "${local.workers_restarted_at}"
        short:
          envVars:
            - name: FRAPPE_STREAM_LOGGING
              value: "1"
            - name: SENTRY_DSN
              value: "${local.sentry_dsn}"
          podAnnotations:
            "instrumentation.opentelemetry.io/inject-python": "true"
            "kubectl.kubernetes.io/restartedAt": "${local.workers_restarted_at}"

      nginx:
        # The frontend only passes Traefik's X-Forwarded-Proto on to gunicorn
        # when this is on. Since frappe_docker PR #2064 (merged 19 Nov 2026)
        # images default it to off, which had ERPNext building its Keycloak
        # redirect_uri with http://, and Keycloak rejecting the login. Safe
        # here: the only caller of this Service is Traefik, which sets the
        # header from the connection itself rather than passing it on.
        envVars:
          - name: TRUST_UPSTREAM_FORWARDED_PROTO
            value: "on"

      socketio:
        envVars:
          - name: FRAPPE_STREAM_LOGGING
            value: "1"

      ingress:
        enabled: false
    EOT
    ,
    # From observed usage: requests ~ 7-day p95, limits ~ 1.5x the 30-day peak.
    # The RQ workers idle at ~150-200m each (they poll the queue).
    yamlencode({
      nginx = { resources = {
        requests = { cpu = "10m", memory = "32Mi" }
        limits   = { cpu = "200m", memory = "128Mi" }
      } }
      socketio = { resources = {
        requests = { cpu = "10m", memory = "48Mi" }
        limits   = { cpu = "200m", memory = "128Mi" }
      } }
      worker = {
        gunicorn = { resources = {
          requests = { cpu = "15m", memory = "384Mi" }
          limits   = { cpu = "1500m", memory = "768Mi" }
        } }
        default = { resources = {
          requests = { cpu = "200m", memory = "192Mi" }
          limits   = { cpu = "2", memory = "768Mi" }
        } }
        short = { resources = {
          requests = { cpu = "200m", memory = "192Mi" }
          limits   = { cpu = "4", memory = "768Mi" }
        } }
        long = { resources = {
          requests = { cpu = "200m", memory = "192Mi" }
          limits   = { cpu = "2", memory = "768Mi" }
        } }
        scheduler = {
          resources = {
            requests = { cpu = "150m", memory = "256Mi" }
            limits   = { cpu = "1250m", memory = "768Mi" }
          }

          # After Valkey restarts, Frappe's cache invalidation thread can go
          # into a tight loop and use a whole core until the scheduler is
          # restarted. It normally uses under 0.1, so restart it after 3
          # minutes above 0.8. (The chart's own probe checks the database and
          # Valkey, which would restart the scheduler whenever they are down.)
          livenessProbe = {
            override = true
            probe = {
              exec = {
                command = ["sh", "-c", <<-EOT
                  read -r up _ < /proc/uptime
                  set -- $(cut -d' ' -f14,15 /proc/1/stat)
                  now=$${up%.*} cpu=$(($1 + $2))
                  [ -f /tmp/liveness ] && read -r then was < /tmp/liveness
                  echo "$now $cpu" > /tmp/liveness
                  [ -z "$then" ] || [ "$now" -le "$then" ] && exit 0
                  # 100 ticks a second, so this is the percentage of one core
                  pct=$(((cpu - was) / (now - then)))
                  [ "$pct" -lt 80 ] || { echo "stuck: $pct% of a core"; exit 1; }
                EOT
                ]
              }
              initialDelaySeconds = 30
              periodSeconds       = 30
              timeoutSeconds      = 5
              failureThreshold    = 6
            }
          }
        }
      }
    }),
  ]
}

module "erpnext_ingress" {
  source = "../modules/ingress"

  name      = "erpnext"
  namespace = kubernetes_namespace_v1.erpnext.metadata[0].name
  domain    = local.erpnext_domain

  target_port = 8080

  existing_service_name      = helm_release.erpnext.name
  existing_service_namespace = kubernetes_namespace_v1.erpnext.metadata[0].name

  homepage = {
    name        = "ERPNext"
    group       = "Apps"
    description = "Business management (ERP)"
    icon        = "sh-frappe-erpnext"
  }
}
