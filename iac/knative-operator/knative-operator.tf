# https://github.com/knative/operator/tree/v1.22.3
# Installs the Knative Operator, which owns the KnativeServing and
# KnativeEventing CRDs and reconciles the Serving/Eventing installs declared in
# iac/knative/. The operator is cluster-scoped (watches all namespaces).
#
# Plus one TEMPORARY WORKAROUND (remove once an operator release fixes the
# upstream bug; removal check and procedure in README.md): a patched copy of
# the redis-source extension manifest is mounted over the one baked into the
# operator image. Everything involved is in this module: kodata/, postrender.sh,
# and the kodata_* locals + kubernetes_config_map_v1.kodata_redis_source + the
# postrender/checksum on helm_release.knative_operator below.

locals {
  knative_operator_chart_version = "v1.22.3"

  # The operator reads extension manifests from /var/run/ko/<component>/
  # <minor version>/..., where <minor version> is the Knative minor the
  # operator ships (not the patch). This path must match postrender.sh.
  knative_operator_minor = join(".", slice(split(".", trimprefix(local.knative_operator_chart_version, "v")), 0, 2))

  kodata_configmap_name    = "knative-operator-kodata-redis-source"
  kodata_redis_source_path = "/var/run/ko/eventing-source/${local.knative_operator_minor}/redis/redis-source.yaml"
  kodata_redis_source_file = "${path.module}/kodata/redis-source-${local.knative_operator_minor}.yaml"
  kodata_postrender_script = "${path.module}/postrender.sh"
}

resource "kubernetes_config_map_v1" "kodata_redis_source" {
  metadata {
    name      = local.kodata_configmap_name
    namespace = kubernetes_namespace_v1.knative_operator.metadata[0].name
    labels = {
      "app.kubernetes.io/name"    = "knative-operator"
      "app.kubernetes.io/version" = local.knative_operator_chart_version
    }
  }

  data = {
    "redis-source.yaml" = file(local.kodata_redis_source_file)
  }
}

resource "helm_release" "knative_operator" {
  name = "knative-operator"

  repository = "https://knative.github.io/operator"
  chart      = "knative-operator"
  version    = local.knative_operator_chart_version

  namespace = kubernetes_namespace_v1.knative_operator.metadata[0].name

  timeout = 300

  set = [
    {
      # Roll the operator pod whenever the overlaid manifest changes. The chart
      # has no extraVolumes hook, so the mount itself is added by postrender;
      # this checksum is the only chart-native lever to get the content into
      # the pod template. The operator also caches manifests by path for the
      # life of the process, so a new pod is required to pick up changes.
      name  = "knative_operator.knative_operator.podAnnotations.checksum/kodata-redis-source"
      value = sha256(file(local.kodata_redis_source_file))
      type  = "string"
    },
  ]

  # TEMPORARY (see the header + README.md): adds the kodata overlay mount.
  postrender = {
    binary_path = local.kodata_postrender_script
  }

  lifecycle {
    # The helm provider cannot pass env vars to a postrender binary, so the
    # ConfigMap name and mount path are literals in postrender.sh. Fail at
    # plan time if they drift from here: a mismatch would otherwise leave the
    # operator pod stuck in ContainerCreating on a missing ConfigMap volume.
    precondition {
      condition     = strcontains(file(local.kodata_postrender_script), local.kodata_configmap_name)
      error_message = "postrender.sh must reference the kodata ConfigMap name ${local.kodata_configmap_name}."
    }

    precondition {
      condition     = strcontains(file(local.kodata_postrender_script), local.kodata_redis_source_path)
      error_message = "postrender.sh must mount the redis manifest at ${local.kodata_redis_source_path} (kodata layout for operator ${local.knative_operator_chart_version})."
    }
  }

  depends_on = [kubernetes_config_map_v1.kodata_redis_source]

  # Requests ~ 7-day p95, limits ~ 1.5x the 30-day peak.
  values = [
    yamlencode({
      knative_operator = {
        knative_operator = {
          resources = {
            requests = { cpu = "10m", memory = "64Mi" }
            limits   = { cpu = "1500m", memory = "128Mi" }
          }
        }
        # operator_webhook keeps its 500m CPU limit: it throttles slightly at it.
        operator_webhook = {
          resources = {
            requests = { cpu = "20m", memory = "256Mi" }
            limits   = { cpu = "500m", memory = "384Mi" }
          }
        }
      }
    }),
  ]
}
