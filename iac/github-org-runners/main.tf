terraform {
  backend "kubernetes" {
    secret_suffix = "github-org-runners"
    config_path   = "../cluster.yml"
    namespace     = "tf-state"
  }

  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.0"
    }

    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.0"
    }
  }
}

provider "helm" {
  kubernetes = {
    config_path = "../cluster.yml"
  }
}

provider "kubernetes" {
  config_path = "../cluster.yml"
}

resource "kubernetes_namespace_v1" "github_org_runners" {
  metadata {
    name = "github-org-runners"

    labels = {
      "velero.io/exclude-from-backup" = "true"
    }
  }
}

locals {
  arc_version = "0.15.1"

  # Auto-update is off, so this pin is what actually runs. ARC creates every
  # scale-set runner with DisableUpdate true (hardcoded in the AutoscalingRunner
  # Set controller's JIT config: "DisableUpdate":"True" in /home/runner/.runner
  # in a runner pod, asserted by the smoke-test workflow). The runner reports
  # it on each poll, and GitHub then never sends the refresh message that
  # triggers its self-update. DISABLE_RUNNER_UPDATE is unrelated: the legacy
  # (summerwind) ARC image's startup script read that env var and translated it
  # into `config.sh --disableupdate`; nothing in this image reads it, so it is
  # not set.
  # The pin is a hard deadline: GitHub stops dispatching jobs to runners once
  # a version passes its runtime deprecation date. Check with:
  #   gh api /repos/jdc-projects/homelab/actions/runners/deprecations/<version>
  # (2.339.1 has no date announced yet; keep this within ~30 days of each
  # upstream actions/runner release and rebuild the image in
  # jdc-projects/runner).
  runner_version = "2.339.1"

  # Rebuilds of the same runner version get a suffix (the build workflow's
  # tag_suffix input): the cluster pulls IfNotPresent, so a reused tag is never
  # picked up. Reset to "" when runner_version changes.
  # -r2: Runner.Worker.dll patched to keep ACTIONS_RESULTS_URL (cache.tf).
  # -r3: OS security updates applied in the build.
  runner_image_suffix = "-r3"

  # Docker-in-Docker sidecar for the runner pods (scale-set.tf). Kept in step
  # with the docker CLI that ghcr.io/jdc-projects/runner inherits from
  # ghcr.io/actions/actions-runner (`docker --version` in a runner pod), so the
  # client never leads or trails the daemon it talks to. Bump with the image.
  # The base is actions-runner at the runner version: the build workflow passes
  # it as BASE_IMAGE, overriding the Dockerfile's default, which is older.
  # 29.3.0 in actions-runner 2.333.1 is not what runs; 29.10.2 in 2.339.1 is.
  # 29.10.2-dind is that same version, so client and daemon match exactly.
  # (The pin already was 29.10.2 for the 29.10.1 CLI in 2.339.0, kept on the
  # same minor for its security fixes; this image caught up.)
  dind_version = "29.10.2"
}
