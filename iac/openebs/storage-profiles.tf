# CDI (KubeVirt's containerized-data-importer) creates a StorageProfile per
# StorageClass but cannot infer capabilities for the unrecognized
# zfs.csi.openebs.io provisioner, leaving every profile "incomplete" and
# CDIStorageProfilesIncomplete / CDIDefaultStorageClassDegraded firing.
# Declare the capability set explicitly instead: all classes here are
# Filesystem-mode and set shared: "yes", so RWO + RWX.
#
# Deleting a StorageClass cascades: CDI deletes its StorageProfile and
# recreates it empty on return, losing this spec. That happened on 2026-08-30
# when the openebs-* classes were accidentally recreated (cc7b884/d0eef77),
# which is when these alerts started. Managing the spec here makes the
# declaration survive - a recreated profile is immediately re-declared.
#
# Existing profiles were imported into state; the CDI operator keeps
# ownership of labels/ownerReferences/status (server-side apply).
#
# This is the only place the profile spec is set. kubevirt/cdi.tf used to
# kubectl-patch the same profiles (RWO only) on every CDI readiness check,
# overwriting this declaration (RWO only, clone strategy "copy"); that patch
# was removed.
resource "kubernetes_manifest" "cdi_storage_profile" {
  for_each = kubernetes_storage_class_v1.openebs_zfs_localpv

  manifest = {
    apiVersion = "cdi.kubevirt.io/v1beta1"
    kind       = "StorageProfile"

    metadata = {
      name = kubernetes_storage_class_v1.openebs_zfs_localpv[each.key].metadata[0].name
    }

    spec = {
      # Smart clone through the zfs VolumeSnapshotClass (openebs-zfs-localpv).
      # This is what CDI picked on its own while this field was unset, and
      # smart clone (or RWX) is what keeps CDIDefaultStorageClassDegraded
      # quiet. The old kubevirt patch forced "copy" (host-assisted), which
      # fired that alert when it re-ran.
      cloneStrategy = "snapshot"
      claimPropertySets = [
        {
          accessModes = ["ReadWriteOnce", "ReadWriteMany"]
          volumeMode  = "Filesystem"
        },
      ]
    }
  }
}
