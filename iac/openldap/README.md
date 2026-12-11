# OpenLDAP

Deploys [osixia/openldap](https://github.com/osixia/container-openldap) (v2, Alpine-based)
alongside [Luminary](https://github.com/wheelybird/luminary) (`ldap-user-manager`) as the
homelab LDAP directory (`dc=idm,dc=homelab`), fronted by Traefik LDAPS termination on
`ldaps://idm.<domain>`.

## Architecture & Bootstrap Notes

- **Schemas & overlays:** `osixia/openldap` v2 ships `core`, `cosine`, `inetorgperson`, and
  `rfc2307bis` schemas by default, and enables the `memberof` and `refint` overlays via
  `OPENLDAP_BOOTSTRAP_MEMBEROF=true` and `OPENLDAP_BOOTSTRAP_REFINT=true`.
- **Root passwords:** `openldap-bootstrap` (init container) hashes the `random_password`
  values from `openldap-env` Secret with Argon2 (`openldap-ctl password hash --stdin`) on
  first boot and runs `container --skip-process` so the long-running `slapd` container does
  not hold plaintext root passwords in its environment.
- **ACLs (`openldap-config.tf`):** `osixia/openldap` v2 is deny-by-default. Luminary binds as
  the MDB rootDN (`cn=<admin>,dc=idm,dc=homelab`), while Keycloak, OCIS, and Vaultwarden bind
  as the directory entry `uid=<admin>,ou=people,dc=idm,dc=homelab`. `66-admin-entry-acl.ldif`
  grants that entry read access to the tree (for `member`, `memberOf`, `displayName`,
  `entryUUID`, `createTimestamp`, `modifyTimestamp`) while keeping `userPassword` and
  `shadowLastChange` denied and anonymous access closed.
- **Storage layout:** The `openldap` PVC mounts `osixia/slapd.d`, `osixia/openldap-data`, and
  `osixia/openldap-backups` via `sub_path` (owned by UID/GID `911`). Legacy Bitnami files
  (`data/`, `slapd.d/`) remain at the PVC root after the 2026-12 migration and can be removed
  manually once no longer needed for rollback.

## Observability

- **Tracing:** Not wired — `slapd` is a C daemon without an OTel SDK, and `wheelybird/luminary`
  is a PHP app without OTel instrumentation.
- **Errors (Sentry):** Skipped — neither OpenLDAP nor Luminary bundles a Sentry SDK upstream.
- **Metrics / Dashboards:** Skipped — neither exposes a Prometheus `/metrics` endpoint
  (OpenLDAP metrics would require enabling `OPENLDAP_BOOTSTRAP_MONITOR=true` plus a separate
  `openldap_exporter` sidecar).
