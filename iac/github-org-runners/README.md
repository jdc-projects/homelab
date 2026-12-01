# GitHub org runners

[Actions Runner Controller](https://docs.github.com/en/actions/concepts/runners/actions-runner-controller)
(ARC) scale set for the `jdc-projects` org: the controller plus one scale set
named `self-hosted` (the label jobs select with `runs-on`), 10–20 ephemeral
runners that live in this cluster. Each runner is a pod that is thrown away
after one job.

## Layout

- `controller.tf` — the scale-set controller Helm release, plus the vendored
  CRDs in `crds/` (re-applied on every `arc_version` bump; see the comment
  there for why).
- `scale-set.tf` — the `self-hosted` scale set: the runner pod template
  (`ghcr.io/jdc-projects/runner`, built in the `jdc-projects/runner` repo),
  its work volume, and the dind sidecar.
- `main.tf` — version pins (`arc_version`, `runner_version`, `dind_version`).

## How jobs run

`containerMode.type` is `kubernetes`, with
`ACTIONS_RUNNER_REQUIRE_JOB_CONTAINER=false` set explicitly on the runner:

- A job **with** a `container:` runs as its own pod, created by the runner's
  k8s hooks: unprivileged, sharing the runner's work volume (mounted at
  `/__w`).
- A job **without** one — every workflow in this repo, and others in the org —
  runs **directly in the runner container** (`/home/runner/_work/<repo>`).

The second is deliberate: requiring containers means adding `container:` to
every workflow in the org. The cost is that those job steps run where the
runner's service-account token is mounted (`self-hosted-gha-rs-kube-mode` can
read secrets and exec into pods in this namespace), so treat `self-hosted` as
trusted workloads only.

This used to work by accident. The chart defaults the variable to `"true"`,
which rejects containerless jobs, and the value here was `"true"` *with literal
quote characters*, which the runner doesn't match against `true`. Use
`type = "string"` on `set` blocks for string values: a bare value is parsed as
a bool or int, which is not a valid env var value.

## Docker: the dind sidecar

Nothing else could provide a daemon. The k3s host has no docker (containerd
only), the runner container is unprivileged (zero capabilities, read-only
cgroups: it can't run `dockerd`), and pod user namespaces (`hostUsers: false`)
work on this node but `dockerd` does not start under them. So each runner pod
carries a privileged `docker:29.x-dind` sidecar:

- It is a native sidecar (an init container with `restartPolicy: Always`): it
  starts before the runner container, gates it on `docker info`, and is torn
  down with it.
- It listens only on `/var/run/docker.sock`, shared with the runner container
  through the `dind-sock` emptyDir. The runner container gets `DOCKER_HOST`
  pointing at it — the standard path, so the docker CLI and buildx plugin that
  ship in the runner image need nothing else. The socket is group-writable for
  gid 123, the `docker` group in the runner image.
- It mounts the work volume at the same path as the runner container
  (`/home/runner/_work`), because bind mounts resolve on the daemon's
  filesystem. `docker run -v "$PWD:/src"` works (the workspace lives on the
  work volume); anything outside `/home/runner/_work`, such as `/tmp`, silently
  mounts an empty directory.
- `dockerd --mtu` is read off the pod's `eth0` at start. Without it `docker0` is
  1500 while Calico VXLAN gives the pod 1450, and containers blackhole on
  full-size packets: DNS and TCP handshakes pass, but TLS responses, downloads
  and `apk`/`apt` installs hang until timeout.
- Image and layer storage is the `docker-data` emptyDir (20Gi cap), which lands
  on the node's xfs root. It has to be a real filesystem for overlayfs: not the
  container's own overlayfs layer (Docker falls back to a copy-everything
  driver) and not the ZFS work volume. It dies with the pod, so nothing
  accumulates, but the worst case is `maxRunners` x the cap against the node's
  free root disk.
- The daemon keeps the classic `overlay2` image store
  (`--feature containerd-snapshotter=false`), which Docker 29 no longer
  defaults to. The containerd store compresses every layer of an image loaded
  from a build (`docker build --load`) and unpacks it again, on one core: a
  7 GB image took 12 minutes to load here, against seconds with `overlay2`.
  Pushing still compresses, so pushes of big images stay slow.

The trade-off is the same as the coder template's docker sidecar: the sidecar
is privileged, i.e. root on the node, for anyone who can run a workflow on
`self-hosted`.

Run `.github/workflows/runner-docker-smoke.yml` (`workflow_dispatch`) after
changing any of this.

### What still doesn't work

- `docker compose`: the plugin isn't in the runner image.
- `uses: ./some-dir` with a `Dockerfile` from inside a job that has a
  `container:` — the k8s hooks can't build it. (Containerless jobs build it
  with docker, which works now.)
- Cold cache: runners are ephemeral, so every job re-pulls its base images, the
  same as GitHub-hosted runners.

## Versions

- Auto-update is off, and not through anything in this module's config: ARC
  creates every scale-set runner with `DisableUpdate` true (`/home/runner/.runner`
  in a runner pod; the smoke-test workflow asserts it), so the version that
  runs is whatever the image ships. `DISABLE_RUNNER_UPDATE` is not what does
  this: it's the legacy ARC image's env var, which that image's startup script
  turned into `config.sh --disableupdate`. Nothing in this image reads it.
- `runner_version` — see the comment in `main.tf`; it is a hard deadline.
- `dind_version` — keep it equal to the docker CLI in the runner image
  (`docker --version` in a runner pod), and bump them together.
- `arc_version` — bump `main.tf`, re-vendor the CRDs (steps in
  `controller.tf`), apply.
