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
      namespace = kubernetes_namespace_v1.knative_eventing.metadata[0].name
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

      # Requests ~ 7-day p95, limits ~ 1.5x the 30-day peak. Data-plane
      # workloads (dispatchers, broker ingress/filter, job-sink, request-reply)
      # get at least 500m so event delivery isn't throttled.
      #
      # eventing-webhook: OOM-killed at ~200Mi RSS during a GitHub-runner
      # burst (2026-12-01), when the API server churned dozens of runner pods
      # through its validating webhooks; its 30-day peak is higher still, so
      # the limit is 768Mi.
      #
      # kafka-source-dispatcher has no usage data (it runs only while a
      # KafkaSource exists); its request drops from the operator's 1 CPU.
      #
      # redis-controller-manager: the operator ships a broken tls-secret
      # (placeholder PEM with no actual cert body) that crashes the
      # RedisStreamSource adapter - upstream bug knative-extensions/
      # eventing-redis#626. The controller's TLSSecretName() falls back to
      # "tls-secret" when the env var is empty (hardcoded default), so we point
      # it at a non-existent name instead. The Get() returns NotFound, the
      # controller skips loading the cert, r.tlsCert stays "", and the adapter
      # uses plain TCP (correct for in-cluster Valkey).
      workloads = [
        {
          name = "eventing-controller"
          resources = [{
            container = "eventing-controller"
            requests  = { cpu = "20m", memory = "384Mi" }
            limits    = { cpu = "1250m", memory = "768Mi" }
          }]
          }, {
          name = "eventing-webhook"
          resources = [{
            container = "eventing-webhook"
            requests  = { cpu = "20m", memory = "384Mi" }
            limits    = { cpu = "750m", memory = "768Mi" }
          }]
          }, {
          name = "imc-controller"
          resources = [{
            container = "controller"
            requests  = { cpu = "20m", memory = "64Mi" }
            limits    = { cpu = "3", memory = "128Mi" }
          }]
          }, {
          name = "imc-dispatcher"
          resources = [{
            container = "dispatcher"
            requests  = { cpu = "10m", memory = "48Mi" }
            limits    = { cpu = "500m", memory = "128Mi" }
          }]
          }, {
          name = "job-sink"
          resources = [{
            container = "job-sink"
            requests  = { cpu = "10m", memory = "32Mi" }
            limits    = { cpu = "500m", memory = "128Mi" }
          }]
          }, {
          name = "kafka-controller"
          resources = [{
            container = "controller"
            requests  = { cpu = "25m", memory = "192Mi" }
            limits    = { cpu = "500m", memory = "512Mi" }
          }]
          }, {
          name = "kafka-source-dispatcher"
          resources = [{
            container = "kafka-source-dispatcher"
            requests  = { cpu = "50m", memory = "256Mi" }
            limits    = { cpu = "1", memory = "1000Mi" }
          }]
          }, {
          name = "kafka-webhook-eventing"
          resources = [{
            container = "kafka-webhook-eventing"
            requests  = { cpu = "25m", memory = "256Mi" }
            limits    = { cpu = "750m", memory = "384Mi" }
          }]
          }, {
          name = "mt-broker-controller"
          resources = [{
            container = "mt-broker-controller"
            requests  = { cpu = "10m", memory = "48Mi" }
            limits    = { cpu = "200m", memory = "128Mi" }
          }]
          }, {
          name = "mt-broker-filter"
          resources = [{
            container = "filter"
            requests  = { cpu = "10m", memory = "48Mi" }
            limits    = { cpu = "500m", memory = "128Mi" }
          }]
          }, {
          name = "mt-broker-ingress"
          resources = [{
            container = "ingress"
            requests  = { cpu = "10m", memory = "32Mi" }
            limits    = { cpu = "500m", memory = "128Mi" }
          }]
          }, {
          name = "pingsource-mt-adapter"
          resources = [{
            container = "dispatcher"
            requests  = { cpu = "10m", memory = "32Mi" }
            limits    = { cpu = "200m", memory = "128Mi" }
          }]
          }, {
          name = "redis-controller-manager"
          env = [{
            container = "manager"
            envVars = [{
              name  = "SECRET_TLS_TLSCERTIFICATE"
              value = "none"
            }]
          }]
          resources = [{
            container = "manager"
            requests  = { cpu = "10m", memory = "32Mi" }
            limits    = { cpu = "200m", memory = "128Mi" }
          }]
          }, {
          name = "request-reply"
          resources = [{
            container = "request-reply"
            requests  = { cpu = "10m", memory = "32Mi" }
            limits    = { cpu = "500m", memory = "128Mi" }
          }]
        },
      ]
    }
  }

  computed_fields = [
    "metadata.labels",
    "metadata.annotations",
  ]

  wait {
    condition {
      type   = "Ready"
      status = "True"
    }
  }
}
