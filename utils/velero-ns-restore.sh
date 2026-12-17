# Don't map a namespace holding a MariaDB to a different one while the original
# still exists: the restored Database, User and Grant resources keep pointing at
# the original MariaDB, so deleting the copy drops the original's databases.
(
NAMESPACE=PLACEHOLDER
velero restore create $NAMESPACE-$(date +%Y%m%d-%H%M%S) --from-schedule nightly --include-namespaces $NAMESPACE  --namespace-mappings $NAMESPACE:$NAMESPACE --restore-volumes=true
)
