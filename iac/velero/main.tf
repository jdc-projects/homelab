terraform {
  backend "kubernetes" {
    secret_suffix = "velero"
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

resource "kubernetes_namespace_v1" "velero" {
  metadata {
    name = "velero"

    labels = {
      "velero.io/exclude-from-backup"      = "true"
      "pod-security.kubernetes.io/enforce" = "privileged"
    }
  }
}
