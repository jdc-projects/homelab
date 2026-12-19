locals {
  keycloak_hostname = "idp.${var.server_base_domain}"

  keycloak_features_enable = [
  ]
  keycloak_features_disable = [
  ]
}

resource "helm_release" "keycloak" {
  name      = "keycloak"
  namespace = kubernetes_namespace.keycloak.metadata[0].name

  repository = "https://codecentric.github.io/helm-charts"
  chart      = "keycloakx"
  version    = "7.4.0"

  timeout = 300

  set_sensitive = [
    {
      name  = "database.password"
      value = random_password.keycloak_db_password.result
    },
    {
      name  = "database.username"
      value = random_password.keycloak_db_username.result
    },
    {
      name  = "extraEnv"
      value = <<-EOF
        - name: KEYCLOAK_ADMIN
          value: ${random_password.keycloak_admin_username.result}
        - name: KEYCLOAK_ADMIN_PASSWORD
          value: ${random_password.keycloak_admin_password.result}
        %{if length(local.keycloak_features_enable) > 0}
        - name: KC_FEATURES
          value: "${join("\\,", local.keycloak_features_enable)}"
        %{endif}
        %{if length(local.keycloak_features_disable) > 0}
        - name: KC_FEATURES_DISABLED
          value: "${join("\\,", local.keycloak_features_disable)}"
        %{endif}
        - name: KC_HOSTNAME
          value: "${local.keycloak_hostname}"
        # Per replica (default 100). Postgres allows 100 connections in all.
        - name: KC_DB_POOL_MAX_SIZE
          value: "40"
        - name: KC_LOG_LEVEL
          value: "INFO"
        - name: KC_TRACING_ENABLED
          value: "true"
        - name: KC_TRACING_ENDPOINT
          value: "http://otel-collector.otel.svc:4317"
        - name: KC_TRACING_PROTOCOL
          value: "grpc"
        - name: KC_TRACING_SERVICE_NAME
          value: "keycloak"
      EOF
    },
  ]

  values = [
    yamlencode({
      args = ["start"]

      # Two, so logins keep working while one restarts (a start takes about a
      # minute). They cluster through the database (the chart's default
      # jdbc-ping stack).
      replicas = 2

      # The chart refuses to put two replicas on one host; there is only one.
      affinity = ""

      # Keep serving while Traefik drops this pod from its endpoints.
      lifecycleHooks = <<-EOT
        preStop:
          exec:
            command: ["sleep", "5"]
      EOT

      http = {
        relativePath = "/"
      }

      # Requests ~ 7-day p95 (heap-dominated, ~1.4Gi). The JVM sizes its heap
      # as a percentage of the memory limit, so 3Gi leaves ~2.1Gi of heap.
      # CPU peaks (~5.5 cores) are startup only: `start` re-augments the build
      # on every boot. 4 cores lets that finish promptly without leaving the
      # pod free to take the whole node.
      resources = {
        requests = { cpu = "25m", memory = "2Gi" }
        limits   = { cpu = "4", memory = "3Gi" }
      }
    })
  ]

  set = [
    {
      name  = "database.vendor"
      value = "postgres"
    },
    {
      name  = "database.hostname"
      value = "${kubernetes_manifest.keycloak_db.manifest.metadata.name}-rw"
    },
    {
      name  = "database.port"
      value = "5432"
    },
    {
      name  = "database.database"
      value = kubernetes_manifest.keycloak_db.manifest.spec.bootstrap.initdb.database
    },
    {
      name  = "database.existingSecret"
      value = kubernetes_secret.db_credentials.metadata[0].name
    },
    {
      name  = "database.existingSecretKey"
      value = "password"
    },
    {
      name  = "proxy.mode"
      value = "xforwarded"
    },
    {
      name  = "ingress.enabled"
      value = "false"
    },
    {
      name  = "serviceMonitor.enabled"
      value = "true"
    },
  ]
}

module "keycloak_ingress" {
  source = "../modules/ingress"

  name      = "keycloak"
  namespace = kubernetes_namespace.keycloak.metadata[0].name
  domain    = local.keycloak_hostname

  target_port = 80

  existing_service_name      = "${helm_release.keycloak.name}-keycloakx-http"
  existing_service_namespace = helm_release.keycloak.namespace
}
