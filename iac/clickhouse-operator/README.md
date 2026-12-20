# clickhouse-operator

Any `ClickHouseInstallation` in this cluster must use the compat image
(`ghcr.io/jdc-projects/clickhouse-compat`) instead of the official
`clickhouse-server` image. See
[jdc-projects/clickhouse-compat](https://github.com/jdc-projects/clickhouse-compat)
for the current tag, the reason, and caveats.

## Nightly backup

ClickHouse stays up where that's safe; `utils/clickhouse-backup-stop.sh` decides.
Any `ClickHouseKeeperInstallation` with a backed-up volume is stopped for the
snapshots (`utils/keeper-backup-stop.sh`), so replicated tables are read-only for
a few minutes: reads work, inserts into them fail. Give each ClickHouse pod one
volume, otherwise the whole installation stops instead.

Keeper is backed up while stopped, so it also comes back stopped after a restore.
`dr.yml` starts it again; after a manual restore, run `datastores-backup-mode.yml`
with `backup-mode=false`.
