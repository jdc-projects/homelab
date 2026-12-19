resource "kubernetes_config_map_v1" "openldap_custom_config" {
  metadata {
    name      = "openldap-custom-config"
    namespace = kubernetes_namespace_v1.openldap.metadata[0].name
  }

  data = {
    # osixia/openldap v2 is deny-by-default and only exposes basic attributes to
    # regular authenticated users. Keycloak, OCIS, and Vaultwarden bind as the
    # uid=<admin>,ou=people entry rather than the rootDN, so grant that entry
    # read access to the directory (including member, memberOf, displayName,
    # entryUUID, createTimestamp, modifyTimestamp) while keeping password
    # attributes denied. Prefix 66 sits in the 6x ten-group right before
    # 69-database-acl-close.ldif.
    "66-admin-entry-acl.ldif" = <<-EOF
      olcAccess: to attrs=userPassword,shadowLastChange
        by dn.exact="uid=${random_password.openldap_admin_username.result},ou=people,dc=idm,dc=homelab" none
        by * break
      olcAccess: to *
        by dn.exact="uid=${random_password.openldap_admin_username.result},ou=people,dc=idm,dc=homelab" read
        by * break
    EOF
  }
}
