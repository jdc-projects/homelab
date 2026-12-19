resource "kubernetes_cluster_role_v1" "cdi_cloner" {
  metadata {
    name = "cdi-cloner"
  }

  rule {
    api_groups = [
      "cdi.kubevirt.io",
    ]
    resources = [
      "datavolumes/source",
    ]
    verbs = [
      "create",
    ]
  }
}
