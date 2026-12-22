locals {
  runner_uid = "1001"
  runner_gid = "1001"
}

resource "helm_release" "runner_scale_set" {
  name = "runner-scale-set"

  repository = "oci://ghcr.io/actions/actions-runner-controller-charts"
  chart      = "gha-runner-scale-set"
  version    = local.arc_version

  namespace = kubernetes_namespace_v1.github_org_runners.metadata[0].name

  timeout = 300

  set = [
    # Listener: ~1m CPU and ~10-36Mi observed.
    {
      name  = "listenerTemplate.spec.containers[0].name"
      value = "listener"
    },
    {
      name  = "listenerTemplate.spec.containers[0].resources.requests.cpu"
      value = "10m"
    },
    {
      name  = "listenerTemplate.spec.containers[0].resources.requests.memory"
      value = "32Mi"
    },
    {
      name  = "listenerTemplate.spec.containers[0].resources.limits.cpu"
      value = "200m"
    },
    {
      name  = "listenerTemplate.spec.containers[0].resources.limits.memory"
      value = "128Mi"
    },
    {
      name  = "githubConfigUrl"
      value = "https://github.com/${var.github_org_name}"
    },
    {
      name  = "githubConfigSecret.github_app_id"
      value = var.github_org_runners_app_id
    },
    {
      name  = "githubConfigSecret.github_app_installation_id"
      value = var.github_org_runners_app_installation_id
    },
    {
      name  = "maxRunners"
      value = "10"
    },
    {
      name  = "minRunners"
      value = "5"
    },
    {
      name  = "runnerScaleSetName"
      value = "self-hosted"
    },
    {
      name  = "containerMode.type"
      value = "kubernetes"
    },
    {
      name  = "containerMode.kubernetesModeWorkVolumeClaim.accessModes[0]"
      value = "ReadWriteOnce"
    },
    {
      name  = "containerMode.kubernetesModeWorkVolumeClaim.storageClassName"
      value = "openebs-zfs-localpv-general-no-backup"
    },
    {
      name  = "containerMode.kubernetesModeWorkVolumeClaim.resources.requests.storage"
      value = "1Gi"
    },
    # Pod-level resources cover the runner and the dind sidecar together, so a
    # job can't get around the limit by doing its work in docker. The request
    # is set explicitly because it would otherwise default to the limit.
    # Sized from observed usage: a runner pod idles at ~25m / ~200Mi (median),
    # and ~10 run at once averaging ~0.4 cores / ~2Gi in total, bursting to
    # several cores per job. The request covers the idle pool plus some slack;
    # bursts use the limit. No memory limit, deliberately.
    {
      name  = "template.spec.resources.requests.cpu"
      value = "150m"
    },
    {
      name  = "template.spec.resources.requests.memory"
      value = "256Mi"
    },
    {
      name  = "template.spec.resources.limits.cpu"
      value = "8"
    },
    {
      name  = "template.spec.initContainers[0].name"
      value = "chown-work"
    },
    {
      name  = "template.spec.initContainers[0].image"
      value = "alpine:3.24.1"
      }, {
      name  = "template.spec.initContainers[0].securityContext.runAsUser"
      value = "0"
    },
    {
      name  = "template.spec.initContainers[0].volumeMounts[0].name"
      value = "work"
    },
    {
      name  = "template.spec.initContainers[0].volumeMounts[0].mountPath"
      value = "/chown"
    },
    # dind sidecar: the reason docker works on these runners at all. The k3s
    # host has no docker (containerd only) so there is no socket to share, the
    # runner container is unprivileged and can't run dockerd itself (zero
    # capabilities, read-only cgroups), and pod user namespaces (hostUsers:
    # false) were tried: dockerd doesn't start under them here either. So one
    # daemon per runner pod, as a native sidecar (an init container with
    # restartPolicy Always, K8s >= 1.29): it starts before the runner
    # container, gates it on the startupProbe, and is torn down with it.
    # Same shape as the chart's own dind mode and the coder template's docker
    # sidecar, including the privileged trade-off.
    {
      name  = "template.spec.initContainers[1].name"
      value = "dind"
    },
    {
      name  = "template.spec.initContainers[1].image"
      value = "docker:${local.dind_version}-dind"
    },
    {
      name  = "template.spec.initContainers[1].restartPolicy"
      value = "Always"
    },
    {
      name  = "template.spec.initContainers[1].securityContext.privileged"
      value = "true"
    },
    {
      # gid of the `docker` group in the runner image: dockerd hands the socket
      # to that group so the unprivileged `runner` user can talk to it.
      name  = "template.spec.initContainers[1].env[0].name"
      value = "DOCKER_GROUP_GID"
    },
    {
      name  = "template.spec.initContainers[1].env[0].value"
      value = "123"
      type  = "string"
    },
    {
      name  = "template.spec.initContainers[1].startupProbe.exec.command[0]"
      value = "docker"
    },
    {
      name  = "template.spec.initContainers[1].startupProbe.exec.command[1]"
      value = "info"
    },
    {
      name  = "template.spec.initContainers[1].startupProbe.initialDelaySeconds"
      value = "0"
    },
    {
      name  = "template.spec.initContainers[1].startupProbe.failureThreshold"
      value = "24"
    },
    {
      name  = "template.spec.initContainers[1].startupProbe.periodSeconds"
      value = "5"
    },
    {
      name  = "template.spec.initContainers[1].resources.requests.cpu"
      value = "100m"
    },
    {
      name  = "template.spec.initContainers[1].resources.requests.memory"
      value = "128Mi"
    },
    {
      # Mounted at the same path as in the runner container: bind mounts are
      # resolved on the daemon's filesystem, so `docker run -v $PWD:...` only
      # finds the job's files if the sidecar sees them where the job does.
      name  = "template.spec.initContainers[1].volumeMounts[0].name"
      value = "work"
    },
    {
      name  = "template.spec.initContainers[1].volumeMounts[0].mountPath"
      value = "/home/runner/_work"
    },
    {
      name  = "template.spec.initContainers[1].volumeMounts[1].name"
      value = "dind-sock"
    },
    {
      name  = "template.spec.initContainers[1].volumeMounts[1].mountPath"
      value = "/var/run"
    },
    {
      name  = "template.spec.initContainers[1].volumeMounts[2].name"
      value = "docker-data"
    },
    {
      name  = "template.spec.initContainers[1].volumeMounts[2].mountPath"
      value = "/var/lib/docker"
    },
    {
      name  = "template.spec.containers[0].name"
      value = "runner"
    },
    {
      name  = "template.spec.containers[0].image"
      value = "ghcr.io/jdc-projects/runner:${local.runner_version}${local.runner_image_suffix}"
    },
    {
      name  = "template.spec.containers[0].env[0].name"
      value = "ACTIONS_RUNNER_CONTAINER_HOOKS"
    },
    {
      name  = "template.spec.containers[0].env[0].value"
      value = "/home/runner/k8s/index.js"
    },
    {
      name  = "template.spec.containers[0].env[1].name"
      value = "ACTIONS_RUNNER_POD_NAME"
    },
    {
      name  = "template.spec.containers[0].env[1].valueFrom.fieldRef.fieldPath"
      value = "metadata.name"
    },
    # Jobs without a `container:` (all of this repo's, and others in the org)
    # run directly in the runner container. The chart defaults this to "true",
    # which rejects them ("Jobs without a job container are forbidden on this
    # runner"); they only used to work by accident, because the value was
    # "\"true\"" — literal quote characters, which the runner compares against
    # "true" and doesn't match. Make the choice explicit. `type = "string"` is
    # how to hand over a real string: a bare --set value arrives as a bool,
    # which is not a valid env var value.
    # The trade-off: those job steps run where the runner's service-account
    # token is mounted (it can read secrets and exec into pods in this
    # namespace). Accepted for the homelab; requiring containers instead means
    # adding `container:` to every workflow in the org.
    {
      name  = "template.spec.containers[0].env[2].name"
      value = "ACTIONS_RUNNER_REQUIRE_JOB_CONTAINER"
    },
    {
      name  = "template.spec.containers[0].env[2].value"
      value = "false"
      type  = "string"
    },
    {
      # The docker CLI (and the buildx plugin) are preinstalled in the runner
      # image; this points them at the dind sidecar's socket (shared via the
      # dind-sock emptyDir). It's the standard path, so nothing else needs
      # configuring.
      name  = "template.spec.containers[0].env[3].name"
      value = "DOCKER_HOST"
    },
    {
      name  = "template.spec.containers[0].env[3].value"
      value = "unix:///var/run/docker.sock"
    },
    {
      # The cache server in cache.tf. The stock runner overwrites this with
      # GitHub's results service on every job; the image patches the runner so
      # this value survives (see README.md). Must end in a slash.
      name  = "template.spec.containers[0].env[4].name"
      value = "ACTIONS_RESULTS_URL"
    },
    {
      name  = "template.spec.containers[0].env[4].value"
      value = "${local.actions_cache_url}/"
    },
    {
      name  = "template.spec.containers[0].volumeMounts[0].name"
      value = "work"
    },
    {
      name  = "template.spec.containers[0].volumeMounts[0].mountPath"
      value = "/home/runner/_work"
    },
    {
      # Shared socket dir with the dind sidecar. /var/run is a symlink to /run
      # in the image, and the kubelet mounts the service-account token under it
      # afterwards, so the token is still there.
      name  = "template.spec.containers[0].volumeMounts[1].name"
      value = "dind-sock"
    },
    {
      name  = "template.spec.containers[0].volumeMounts[1].mountPath"
      value = "/var/run"
    },
    {
      name  = "template.spec.volumes[0].name"
      value = "work"
    },
    {
      name  = "template.spec.volumes[0].ephemeral.volumeClaimTemplate.spec.accessModes[0]"
      value = "ReadWriteOnce"
    },
    {
      name  = "template.spec.volumes[0].ephemeral.volumeClaimTemplate.spec.storageClassName"
      value = "openebs-zfs-localpv-general-no-backup"
    },
    {
      name  = "template.spec.volumes[0].ephemeral.volumeClaimTemplate.spec.resources.requests.storage"
      value = "5Gi"
    },
    {
      # dind-sock: the /var/run shared between sidecar and runner (a unix
      # socket and a pidfile, so memory-backed). sizeLimit is only set because
      # --set can't express a bare `emptyDir: {}`.
      name  = "template.spec.volumes[1].name"
      value = "dind-sock"
    },
    {
      name  = "template.spec.volumes[1].emptyDir.medium"
      value = "Memory"
    },
    {
      name  = "template.spec.volumes[1].emptyDir.sizeLimit"
      value = "64Mi"
    },
    {
      # docker-data: the sidecar's image/layer storage. overlayfs needs a real
      # filesystem underneath: not the container's own writable layer (which is
      # overlayfs itself, where Docker falls back to a copy-everything driver),
      # and not ZFS (the work volume's backing fs), which is also refused. An
      # emptyDir lands on the node's xfs root, so it is capped — going over
      # evicts the pod; budget maxRunners x this against the node's free root
      # disk. It dies with the pod, so nothing accumulates.
      name  = "template.spec.volumes[2].name"
      value = "docker-data"
    },
    {
      name  = "template.spec.volumes[2].emptyDir.sizeLimit"
      value = "20Gi"
    },
  ]


  set_sensitive = [
    {
      name  = "githubConfigSecret.github_app_private_key"
      value = var.github_org_runners_app_private_key
    }
  ]

  set_list = [
    {
      name = "template.spec.initContainers[0].command"
      value = [
        "sh", "-c",
        "chown -R ${local.runner_uid}:${local.runner_gid} /chown",
      ]
    },
    {
      name = "template.spec.containers[0].command"
      value = [
        "/bin/sh", "-c",
        "/home/runner/run.sh",
      ]
    },
    {
      # A shell wrapper for one reason: docker0 (and the veths hanging off it)
      # must not be larger than the pod's eth0, or containers blackhole on
      # full-size packets — DNS and handshakes pass, but anything that fills a
      # segment (TLS responses, fetches, apt) hangs until timeout. Calico VXLAN
      # gives the pod 1450; Docker defaults to 1500. Read it off eth0 at start
      # rather than hardcoding, so it tracks the CNI. It needs `sh -c` because
      # Kubernetes only expands `$(VAR)` env references in command/args, not
      # command substitutions.
      # The explicit --host keeps the entrypoint from adding its default
      # tcp://0.0.0.0:2375 listener alongside it. (No braces around
      # $DOCKER_GROUP_GID on purpose: Helm's --set list syntax treats them as
      # delimiters.)
      # --feature containerd-snapshotter=false keeps the classic overlay2 image
      # store, which Docker 29 no longer defaults to. With the containerd store,
      # every `docker build --load` gzips each layer into containerd's content
      # store and unpacks it again: CPU-bound and single-threaded, so a 7 GB
      # image took 12 minutes to load on these cores. overlay2 hands BuildKit's
      # layers over without compressing them.
      name = "template.spec.initContainers[1].command"
      value = [
        "/bin/sh", "-c",
        "exec /usr/local/bin/dockerd-entrypoint.sh dockerd --host=unix:///var/run/docker.sock --group=$DOCKER_GROUP_GID --mtu=$(cat /sys/class/net/eth0/mtu) --feature containerd-snapshotter=false",
      ]
    },
  ]

  depends_on = [
    helm_release.actions_runner_controller
  ]
}
