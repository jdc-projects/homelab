# erpnext

## Restarting Valkey

Frappe's scheduler can go into a tight loop (one full core) when Valkey restarts. Its liveness
probe (`erpnext.tf`) detects that and restarts it after about 4 minutes, so
expect one scheduler restart each time.
