# https://knative.dev/docs/install/operator/knative-with-operators/#installing-knative-eventing-with-event-sources
#
# Knative Eventing, reconciled by the Knative Operator. Built-in sources
# (PingSource, ApiServerSource) ship with Eventing. The Kafka and Redis source
# extensions are enabled explicitly:
#   - source.kafka: installs the Kafka eventing extension (KafkaSource data
#     plane only — NOT the Kafka broker/channel data plane; see README).
#   - source.redis: installs the (alpha) RedisStreamSource.
# The backing Kafka and Valkey instances live with the tests (tests-kafka.tf,
# tests-valkey.tf), reusing the already-installed Strimzi operator and the
# established valkey.io Helm chart.

resource "kubernetes_manifest" "knative_eventing" {
  manifest = {
    apiVersion = "operator.knative.dev/v1beta1"
    kind       = "KnativeEventing"

    metadata = {
      name      = "knative-eventing"
      namespace = kubernetes_namespace.knative_eventing.metadata[0].name
    }

    spec = {
      version = local.knative_version

      source = {
        # The Eventing CRD marks every source sub-object as required, so each
        # must be present (the unenabled ones explicitly disabled).
        ceph     = { enabled = false }
        github   = { enabled = false }
        gitlab   = { enabled = false }
        rabbitmq = { enabled = false }

        # Kafka eventing extension: KafkaSource data plane only (kafka-source-
        # dispatcher). The Kafka broker/channel data plane is NOT included.
        kafka = {
          enabled = true
        }

        # (Alpha) RedisStreamSource.
        redis = {
          enabled = true
        }
      }

      # The operator ships a broken tls-secret (placeholder PEM with no actual
      # cert body) that crashes the RedisStreamSource adapter — upstream bug
      # knative-extensions/eventing-redis#626. The controller's TLSSecretName()
      # falls back to "tls-secret" when the env var is empty (hardcoded default),
      # so we point it at a non-existent name instead. The Get() returns NotFound,
      # the controller skips loading the cert, r.tlsCert stays "", and the adapter
      # uses plain TCP (correct for in-cluster Valkey).
      workloads = [{
        name = "redis-controller-manager"
        env = [{
          container = "manager"
          envVars = [{
            name  = "SECRET_TLS_TLSCERTIFICATE"
            value = "none"
          }]
        }]
        }, {
        # The operator's default is requests 50Mi / limits 200Mi. The webhook
        # was OOM-killed at ~200Mi RSS during a GitHub-runner burst (2026-12-01
        # 19:12 UTC) while the API server was churning dozens of runner pods
        # through its validating webhooks. 512Mi gives ~2.5x headroom over the
        # observed peak; the request is raised off 50Mi because steady-state is
        # well above that and a 50Mi request was just misleading.
        name = "eventing-webhook"
        resources = [{
          container = "eventing-webhook"
          requests = {
            memory = "100Mi"
          }
          limits = {
            memory = "512Mi"
          }
        }]
      }]
    }
  }

  computed_fields = [
    "metadata.labels",
    "metadata.annotations",
  ]
}
