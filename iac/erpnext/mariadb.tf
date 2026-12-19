# Moved onto online nightly backups on 2026-12-17: restoring a velero backup from
# before then needs the steps in iac/modules/README.md.
module "db" {
  source = "../modules/mariadb"

  namespace = kubernetes_namespace.erpnext.metadata[0].name
  name      = "erpnext-db"

  size        = "10Gi"
  backup_size = "2Gi"
}
