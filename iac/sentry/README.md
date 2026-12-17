# Sentry

Self-hosted Sentry deployed via the [sentry-kubernetes/charts](https://github.com/sentry-kubernetes/charts)
Helm chart, running against in-cluster dependencies (CloudNative-PG, Valkey,
Strimzi Kafka, Altinity ClickHouse, RustFS) with **OIDC SSO** provided by the
[`sentry-auth-oidc`](https://github.com/siemens/sentry-auth-oidc) plugin baked
into a custom image ([jdc-projects/sentry-oidc](https://github.com/jdc-projects/sentry-oidc)).

The plugin is installed and its `OIDC_*` settings are injected into
`sentry.conf.py` (see `config.sentryConfPy` in `sentry.tf`). A Keycloak OIDC
client (`keycloak.tf`) and three Traefik IngressRoutes (web, relay, api) are
provisioned automatically (see Ingress below).

## One-time post-deploy setup

Sentry's auth providers are **per-organization**: the OIDC provider is installed
and configured globally, and the post-deploy bootstrap Job (`bootstrap.tf`)
pre-selects it on the org. What remains manual is the one-time **verification**
click — Sentry requires it as a lockout-safety gate (prove SSO works before
relying on it), and it doubles as the end-to-end test of the Keycloak round-trip.

### 1. Retrieve the initial admin password

```bash
cd iac/sentry
tofu output -raw admin_password
# admin email:
tofu output -raw admin_email
```

> Equivalent cluster-side lookup (no tofu state needed):
> `kubectl -n sentry get secret sentry-secrets -o jsonpath='{.data.admin-password}' | base64 -d`

### 2. Log in and verify OIDC SSO

1. Open `https://sentry.<domain>/` and sign in with the admin email + password
   above. (The org slug is `sentry`, so the login URL is `/auth/login/sentry/`.)
2. Go to **Settings → Authentication**:
   `https://sentry.<domain>/settings/sentry/auth/`
3. **Keycloak** is already selected as the provider (the bootstrap Job sets
   `sentry:auth_provider=oidc`) — click **Configure**.
4. Sentry redirects to Keycloak — authenticate there and return. That
   verification step is what flips SSO to active.
5. Sign out. The login page now shows the **Keycloak** SSO button.

The OIDC redirect URI registered on the Keycloak client is
`https://sentry.<domain>/auth/sso/` (set in `keycloak.tf`).

### Post-deploy bootstrap (automated)

The `sentry-bootstrap` Job (`bootstrap.tf`) runs after each deploy and
idempotently:

- sets the admin user's password to match the `sentry-secrets` Secret (guards
  against the chart's `createuser` hook leaving it out of sync after an
  interrupted reinstall — `createuser` won't reset an existing user); re-runs
  automatically if the password is rotated (`replace_triggered_by`).
- pre-selects the OIDC provider on the org (`sentry:auth_provider=oidc`), so
  only the one-time verification click above is manual.

Last-resort manual reset (reads the password from the cluster Secret):

```bash
PASS=$(kubectl -n sentry get secret sentry-secrets -o jsonpath='{.data.admin-password}' | base64 -d)
kubectl -n sentry exec -i deploy/sentry-web -- sentry django shell <<EOF
from django.contrib.auth import get_user_model
User = get_user_model()
u = User.objects.get(email="$(tofu -chdir=iac/sentry output -raw admin_email)")
u.set_password("$PASS")
u.is_superuser = u.is_staff = u.is_active = True
u.save()
print("reset:", u.email)
EOF
```

## Signup

Email/password signup is off: `auth.register: false` in `sentry.tf`. Sentry
only offers registration when that flag and the `auth.allow-registration`
option are both on, and the option is off (Sentry's default).

Keycloak signups are separate and stay on. The SSO pipeline creates the account
and the org membership (default role) without consulting either switch, so a
first-time Keycloak login gets a "continue" page and then an account. Anyone
with an account in the realm therefore becomes a member, so the realm's own
user policy is Sentry's. Inviting people by email still works: a valid invite
allows registration even with signup off.

## Ingress (three routes, geoblock per route)

`ingress.tf` builds three IngressRoutes on `sentry.<domain>` with the shared
ingress module. Sentry handles its own auth, so none use edge auth; what
differs is the match and whether the UK-only geoblock middleware is attached.

| Route | Matches | Backend | Reachable from |
|---|---|---|---|
| `sentry-relay` | `^/api/(store/|[1-9][0-9]*/)` | Relay | anywhere, DSN only |
| `sentry-api` | the allow-list in `sentry_api_public_paths` | Sentry web | anywhere, token required |
| `sentry-web` | everything else | Sentry web | UK only |

- **`sentry-relay`** is SDK ingestion (envelopes, minidumps, CSP reports, cron
  check-ins). It is world-open because browser SDKs report from wherever users
  are, and a DSN key is public by design.
- **`sentry-api`** is the token-authenticated API that CI calls from outside the
  UK: what `sentry-cli` needs for releases and uploads, and what the
  `jianyuan/sentry` provider needs for `sentry_team`, `sentry_project` and
  `sentry_key`. That includes `internal/health/`, which the provider calls at
  startup and aborts on unless it gets a 200.
- **`sentry-web`** keeps the geoblock: the UI, SSO, `/api/0/auth/*`, users,
  auth tokens, org members and settings, event reading, and `/api/0/relays/*`
  (UK-only because `SENTRY_RELAY_OPEN_REGISTRATION` is on).

Things to know:

- **Nothing rate-limits ingestion.** No DSN key has a rate limit and no
  `project-abuse-quota.*` option is set, so Relay's per-request limits are the
  only cap on what a public DSN can push. Setting quotas is deferred to a
  hardening pass.
- **Tokens work worldwide on the open paths.** Give CI a token scoped to what it
  does (`org:read` + `project:releases` for `sentry-cli`, team and project
  read/write for the provider), not the admin token the bootstrap Job mints.
- **A non-UK pipeline getting an empty 403** on an `/api/0/` path has hit one
  that isn't listed. Add the path to `sentry_api_public_paths` rather than
  widening a prefix.
- The only listed paths that answer without a token are the API index and the
  tokenised install-link download for mobile builds
  (`files/installablepreprodartifact/…`).

## Upgrading the chart

`sentry_chart_version` and `sentry_image` are in `versions.tf`. The image tag
has to carry the chart's appVersion, since every other component runs on that,
and is built in `jdc-projects/sentry-oidc`. Check Sentry's upgrade page first:
its hard-stops list decides whether the jump is allowed, and the chart's
CHANGELOG lists the breaking changes per major version.

The chart renders its workers (consumers, relay, taskworkers) as
`post-install,post-upgrade` hooks, and Helm creates hook resources and then
forgets them. So when a new chart version stops rendering one, nothing deletes
the old Deployment: it keeps running the previous Sentry against the upgraded
database, in the same consumer groups as whatever replaced it. After an
upgrade, look for what the previous chart left behind:

```bash
kubectl -n sentry get deploy,rs,cm,sa -L helm.sh/chart
```

Whatever is still labelled with the old chart version, apart from the
zero-replica old ReplicaSets of live Deployments, is an orphan and has to be
deleted by hand. Going from 33.1.0 to 37.0.1 left twelve this way. A consumer
group whose only member was one of them stays in Kafka with its last offsets
until it expires; that is not lag.

The hooks with a `hook-succeeded` delete policy (db-init, user-create and the
snuba hooks) are removed when they complete, so no failed Job left in the
namespace after an upgrade means they all ran. The Kafka provisioning job is a
pre-upgrade hook: it creates any topics the new version needs, and never
deletes ones that have left its list.

## Notes

- **Backup scope** (velero): the CNPG Postgres DB (`sentry-db`, on
  `openebs-zfs-localpv-random`) holds orgs, projects, users, rules, tokens and
  event bodies (nodestore); RustFS (`rustfs-data`, on `openebs-zfs-localpv-bulk`)
  holds the file store (source maps, debug files, attachments, avatars). Both
  are backed up. ClickHouse, Kafka and taskbroker volumes use
  `openebs-zfs-localpv-bulk-no-backup` (skipped via the velero
  resource-policy): Kafka and taskbroker only hold in-flight work, and
  ClickHouse is the event index, treated as disposable in DR. After a restore,
  issues come back but their past events can't be browsed or searched;
  ClickHouse/Kafka come back empty (schema + topics re-provisioned by the
  operators/jobs).
- **Nightly backup** stops only workloads with a backed-up volume, so it leaves
  Kafka and ClickHouse running. Of `sentry-db` it stops just the replica, for
  roughly ten minutes; the primary keeps serving and is snapshotted live
  (`utils/postgres-backup-fence.sh`). Kafka must stay up: Relay drops events it
  can't deliver.
- **Valkey is unauthenticated** (mirrors the PostHog module). The valkey.io chart
  uses ACL-based auth (`auth.aclUsers`), not a simple `auth.password`; wiring
  that is deferred to a hardening pass.
- **PgBouncer** runs in `session` mode so the chart's init hooks can run Django
  migrations through the same host the app uses.
- **ClickHouse** uses the AVX2-compat image (`clickhouse_compat_image`) and sets
  `allow_dimensions_outside_sorting_key=1` (Snuba's migrations require it).
- **ClickHouse system logs** are kept for 30 days, with `text_log` at
  `information` (`clickhouse_log_retention_days` in `clickhouse.tf`). Left at the
  operator's defaults they have no TTL and fill the data volume. Changing a log
  table's definition makes ClickHouse rename the old table to `<name>_0`; the
  `clickhouse-log-cleanup` Job drops those copies on deploy, so ClickHouse's own
  log history from before such a change is lost. Sentry's data is untouched.
