# Read-only cluster access for Homepage's discovery (kubernetes.yaml, mode: cluster): it
# lists IngressRoutes carrying gethomepage.dev annotations (set by the ingress module's
# `homepage` input), then reads pods and metrics for each app's status and CPU / memory.
resource "kubernetes_service_account_v1" "homepage" {
  metadata {
    name      = "homepage"
    namespace = kubernetes_namespace_v1.homepage.metadata[0].name
  }
}

resource "kubernetes_cluster_role_v1" "homepage" {
  metadata {
    name = "homepage"
  }

  rule {
    api_groups = [""]
    resources  = ["namespaces", "pods", "nodes"]
    verbs      = ["get", "list"]
  }

  rule {
    api_groups = ["traefik.io"]
    resources  = ["ingressroutes"]
    verbs      = ["get", "list"]
  }

  rule {
    api_groups = ["metrics.k8s.io"]
    resources  = ["nodes", "pods"]
    verbs      = ["get", "list"]
  }

  # Homepage checks the IngressRoute CRD exists before listing.
  rule {
    api_groups     = ["apiextensions.k8s.io"]
    resources      = ["customresourcedefinitions"]
    resource_names = ["ingressroutes.traefik.io", "ingressroutes.traefik.containo.us"]
    verbs          = ["get"]
  }
}

resource "kubernetes_cluster_role_binding_v1" "homepage" {
  metadata {
    name = "homepage"
  }

  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = kubernetes_cluster_role_v1.homepage.metadata[0].name
  }

  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account_v1.homepage.metadata[0].name
    namespace = kubernetes_service_account_v1.homepage.metadata[0].namespace
  }
}
