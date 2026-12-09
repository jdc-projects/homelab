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

resource "kubernetes_namespace" "github_org_runners" {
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
  # (2.338.2 has no date announced yet; 2.338.1 before it expires 2027-01-04.
  # Keep this within ~30 days of each upstream actions/runner release and
  # rebuild the image in jdc-projects/runner).
  #
  # The -r2 suffix is the image's own revision, from the tag_suffix input of its
  # build workflow, not a runner version: the runner is still 2.338.2, but the
  # image was rebuilt on yq v4.54.3, which is built with go1.27.3. The previous
  # yq, v4.45.4, was built with go1.24.3 and carried three criticals. A rebuild
  # needs a new tag: the runner pods pull with IfNotPresent.
  runner_version = "2.338.2-r2"

  # Docker-in-Docker sidecar for the runner pods (scale-set.tf). Kept in step
  # with the docker CLI that ghcr.io/jdc-projects/runner inherits from
  # ghcr.io/actions/actions-runner (`docker --version` in a runner pod), so the
  # client never leads or trails the daemon it talks to. Bump with the image.
  # The base is actions-runner at the runner version: the build workflow passes
  # it as BASE_IMAGE, overriding the Dockerfile's default, which is older.
  # 29.3.0 in actions-runner 2.333.1 is not what runs; 29.9.2 in 2.338.2 is.
  # 29.9.3-dind is the same minor as that and clears the criticals 29.9.2-dind
  # carries.
  dind_version = "29.9.3"
}
