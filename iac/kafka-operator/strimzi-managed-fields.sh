#!/bin/sh
# Makes server-side apply work again on Strimzi custom resources whose managed
# fields were recorded under an API version the CRDs no longer serve.
# Run by terraform_data.strimzi_managed_fields in kafka-operator.tf, once the
# CRDs for the pinned version are in place.
#
# Why: every managedFields entry records the API version its field set was
# captured in, and an apply converts the object to each entry's version to work
# out what that manager owns. Once the CRD drops that version the conversion
# fails and the whole apply is rejected:
#   request to convert CR to an invalid group/version: kafka.strimzi.io/v1beta2
# (kubernetes/kubernetes#111937). Reads and plain updates keep working, so the
# operator is not affected; apply-based tooling is, i.e. Tofu. Going from
# Strimzi 0.4x to 1.x removes v1beta2 and leaves these entries behind: the
# conversion tool re-saves every object in crd-upgrade, but that does not
# rewrite them.
#
# Fix: a merge patch that sets metadata.managedFields to a list holding one
# empty entry. That is the API server's reset form - an empty list cannot be
# told apart from "not sent", which means "keep what is there" - and it leaves
# the object with no managed fields, which the next applies and updates
# rebuild. Only ownership bookkeeping is lost.
#
# The catch: on the first apply to an object with no managed fields, the API
# server attributes everything already on it to a stand-in manager named
# "before-first-apply", so an apply that changes an existing field is rejected
# as a conflict with it. That apply has to be forced once: on a
# kubernetes_manifest, a field_manager block with force_conflicts = true, out
# again afterwards. An apply that only adds or restates fields is fine as is.
#
# Each object is checked with a dry-run first (nothing is persisted by one), so
# this is a no-op once every object applies cleanly.
#
# Usage: KUBECONFIG=... sh strimzi-managed-fields.sh [--check]
#   --check  report only, and exit 1 if anything would be reset

set -eu

check=0
[ "${1:-}" = "--check" ] && check=1

found=0

# The error a server-side apply would get for this object, or nothing. The
# manifest carries only the identity, so the apply would claim no fields.
apply_error() { # kind namespace name
  printf 'apiVersion: %s/%s\nkind: %s\nmetadata:\n  name: %s\n  namespace: %s\n' \
    "$group" "$storage" "$1" "$3" "$2" |
    kubectl apply --server-side --force-conflicts --field-manager=strimzi-managed-fields-check \
      --dry-run=server -f - 2>&1 ||
    true
}

crds="$(kubectl get crd -o name | grep -E '\.strimzi\.io$' | sed 's|.*/||' || true)"
[ -n "$crds" ] || { echo "no Strimzi CRDs found" >&2; exit 1; }

for crd in $crds; do
  plural="${crd%%.*}"
  group="${crd#*.}"
  resource="${plural}.${group}"
  storage="$(kubectl get "crd/$crd" -o jsonpath='{.spec.versions[?(@.storage==true)].name}')"
  [ -n "$storage" ] || continue
  kubectl wait --for=condition=Established --timeout=120s "crd/$crd" >/dev/null

  objects="$(kubectl get "$resource" -A -o jsonpath='{range .items[*]}{.kind}{" "}{.metadata.namespace}{" "}{.metadata.name}{"\n"}{end}')"
  [ -n "$objects" ] || continue

  while read -r kind ns name; do
    [ -n "$name" ] || continue
    # Strimzi kinds are all namespaced; leave scope empty for any that are not.
    scope=""
    [ -n "$ns" ] && scope="-n $ns"

    out="$(apply_error "$kind" "$ns" "$name")"
    case "$out" in
      *"invalid group/version"*) ;;
      *"rror"*)
        printf 'warning: could not tell whether %s %s/%s needs its managed fields cleared: %s\n' \
          "$kind" "$ns" "$name" "$(printf '%s\n' "$out" | head -1)" >&2
        continue
        ;;
      *) continue ;;
    esac

    found=$((found + 1))
    if [ "$check" -eq 1 ]; then
      printf '%s %s/%s: server-side apply fails, managed fields hold a removed API version\n' \
        "$kind" "$ns" "$name"
      continue
    fi

    printf '%s %s/%s: clearing managed fields\n' "$kind" "$ns" "$name"
    # shellcheck disable=SC2086 # scope is deliberately word split
    kubectl $scope patch "$resource" "$name" --type=merge \
      -p '{"metadata":{"managedFields":[{}]}}' >/dev/null

    out="$(apply_error "$kind" "$ns" "$name")"
    case "$out" in
      *"invalid group/version"*)
        printf '%s %s/%s: server-side apply still fails after clearing its managed fields: %s\n' \
          "$kind" "$ns" "$name" "$(printf '%s\n' "$out" | head -1)" >&2
        exit 1
        ;;
    esac
  done <<EOF
$objects
EOF
done

if [ "$check" -eq 1 ]; then
  echo "strimzi-managed-fields: $found object(s) need their managed fields cleared"
  [ "$found" -eq 0 ]
else
  echo "strimzi-managed-fields: cleared $found object(s)"
fi
