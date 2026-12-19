#!/usr/bin/env sh
# TEMPORARY WORKAROUND for an upstream knative/operator bug. Remove this hook
# (and the kodata/ overlay + the postrender/checksum in knative-operator.tf)
# once an operator release fixes it. Removal check and procedure: README.md.
#
# Helm post-render hook for the knative-operator chart (used by
# helm_release.knative_operator in knative-operator.tf).
#
# The chart has no extraVolumes/extraVolumeMounts values, so this adds the one
# mount we need: the patched redis-source extension manifest
# (kodata/redis-source-<minor>.yaml, via kubernetes_config_map_v1.kodata_redis_source)
# mounted over the copy baked into the operator image. The operator reads
# extension manifests from /var/run/ko on every reconcile, and its
# InjectNamespace transform makes three of the upstream docs collide with core
# Eventing objects (see the header of the kodata file). Overlaid, the
# collisions are gone and the reconcile loop converges.
#
# Usage: stdin = rendered chart manifests, stdout = patched manifests.
# Requires mikefarah/yq v4 (present on the self-hosted runners and in dev).
#
# The two values below are literals because the helm provider cannot pass env
# vars to a postrender binary. knative-operator.tf mirrors them and has a
# precondition that fails the plan if they drift.
#
# KODOCS_REDIS_SOURCE_PATH must match the kodata layout of the pinned chart
# version: eventing-source/<knative minor>/redis/redis-source.yaml. When
# bumping the chart version, update it here AND regenerate the kodata file.
#
# The "(select(...) | ...) // ." idiom applies an edit only to the matching
# document and passes every other document through unchanged. -c keeps helm's
# indentless sequence style so the stored release manifest stays diff-able.
set -eu

export KODOCS_CONFIGMAP_NAME="knative-operator-kodata-redis-source"
export KODOCS_REDIS_SOURCE_PATH="/var/run/ko/eventing-source/1.22/redis/redis-source.yaml"

yq -c '
  (
    select(.kind == "Deployment" and .metadata.name == "knative-operator")
    | .spec.template.spec.volumes = ((.spec.template.spec.volumes // []) + [{
        "name": "kodata-redis-source",
        "configMap": {
          "name": strenv(KODOCS_CONFIGMAP_NAME),
          "items": [{"key": "redis-source.yaml", "path": "redis-source.yaml"}]
        }
      }])
    | .spec.template.spec.containers[] |= (
        (select(.name == "knative-operator")
         | .volumeMounts = ((.volumeMounts // []) + [{
             "name": "kodata-redis-source",
             "mountPath": strenv(KODOCS_REDIS_SOURCE_PATH),
             "subPath": "redis-source.yaml",
             "readOnly": true
           }]))
        // .
      )
  )
  // .
'
