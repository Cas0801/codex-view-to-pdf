#!/bin/sh
set -eu
script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
build_dir=$(mktemp -d "${TMPDIR:-/tmp}/codex-view-pdf.XXXXXXXX")
trap 'rm -rf "$build_dir"' EXIT
swiftc -O -module-cache-path "$build_dir/cache" "$script_dir/export.swift" -o "$build_dir/export"
"$build_dir/export" "$@"
