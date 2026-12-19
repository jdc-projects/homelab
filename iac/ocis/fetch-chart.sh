#!/usr/bin/env bash
# Data source program for data.external.ocis_chart (ocis.tf): makes sure the
# pinned ocis-charts commit is on disk and prints the chart's path.
# stdin: {"commit_sha": "<sha>"}   stdout: {"path": "<chart dir>"}
#
# The path contains the commit, so it - and with it the release - only changes
# when the pin does.
set -euo pipefail

sha=$(yq -p json -r '.commit_sha')
dir="./ocis-charts/${sha}"

if [ ! -f "${dir}/charts/ocis/Chart.yaml" ]; then
  # Fetch next to the target and move into place, so an interrupted fetch is
  # never mistaken for a complete one.
  tmp="${dir}.tmp.$$"
  trap 'rm -rf "${tmp}"' EXIT
  mkdir -p "${tmp}"
  {
    git -C "${tmp}" init -q
    git -C "${tmp}" fetch -q --depth 1 https://github.com/owncloud/ocis-charts.git "${sha}"
    git -C "${tmp}" checkout -q FETCH_HEAD
  } >&2
  rm -rf "${dir}"
  mv "${tmp}" "${dir}"
fi

printf '{"path":"%s/charts/ocis"}\n' "${dir}"
