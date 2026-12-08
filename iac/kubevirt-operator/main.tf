terraform {
  backend "kubernetes" {
    secret_suffix = "kubevirt-operator"
    config_path   = "../cluster.yml"
    namespace     = "tf-state"
  }

  required_providers {
    kubectl = {
      source  = "alekc/kubectl"
      version = "~> 2.0"
    }

    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.0"
    }

    http = {
      source  = "hashicorp/http"
      version = "~> 3.0"
    }
  }
}

provider "kubectl" {
  config_path = "../cluster.yml"
}

provider "kubernetes" {
  config_path = "../cluster.yml"
}

locals {
  kubevirt_version = "v1.10.0"
  cdi_version      = "v1.67.0"
}
