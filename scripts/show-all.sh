#!/usr/bin/env bash
# Prints everything the lab has created, section by section, for a README screenshot.
#
# Usage: bash scripts/show-all.sh <kube-context> <lab-namespace> <local-namespace>
set -uo pipefail

ctx="${1:?kube context}"
lab="${2:?lab namespace}"
local_ns="${3:?local namespace}"

section() { printf '\n== %s\n' "$1"; shift; "$@" 2>&1; }
k() { kubectl --context "$ctx" "$@"; }

section "Providers" k get providers.pkg.crossplane.io
section "Functions" k get functions.pkg.crossplane.io
section "APIs (XRDs)" k get xrd
section "Compositions" k get compositions
section "Local databases ($local_ns)" k -n "$local_ns" get statefulsets,pods,services
section "Connections to servers (ProviderConfigs)" k -n "$lab" get providerconfigs.postgresql.sql.m.crossplane.io,providerconfigs.mysql.sql.m.crossplane.io,providerconfigs.mssql.sql.m.crossplane.io,providerconfigs.azure.m.upbound.io
section "Database servers" k -n "$lab" get databaseservers.db.lefrancis.org
section "App databases" k -n "$lab" get appdatabases.db.lefrancis.org
section "Everything Crossplane manages ($lab)" k -n "$lab" get managed
section "Secrets ($lab, names only)" k -n "$lab" get secrets
