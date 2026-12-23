#!/usr/bin/env bash
# The one place database Secrets are created. A password already in a Secret is kept.
#
#   azure: <name>-admin in the lab namespace, for an Azure server request. The Azure
#          server reads the password, and the ProviderConfig made with the server
#          reads username, password, endpoint and port. The endpoint is the address
#          Azure gives the server, which follows from its name.
#   local: <engine>-admin in the local namespace, for the database StatefulSet,
#          and local-<engine>-conn in the lab namespace, for the ProviderConfig,
#          both with the same password.
#
# Usage: bash scripts/server-secret.sh <kube-context> <lab-namespace> <engine> azure <server-name>
#        bash scripts/server-secret.sh <kube-context> <lab-namespace> <engine> local <local-namespace>
set -euo pipefail

ctx="${1:?kube context}"
lab="${2:?lab namespace}"
engine="${3:?engine: postgres, mysql or mssql}"
mode="${4:?mode: azure or local}"
arg="${5:?server name (azure) or local namespace (local)}"

case "$engine" in
  postgres) port=5432; local_user=postgres ;;
  mysql) port=3306; local_user=root ;;
  mssql) port=1433; local_user=sa ;;
  *) echo "unknown engine: $engine" >&2; exit 1 ;;
esac

k() { kubectl --context "$ctx" "$@"; }
namespace() { k create namespace "$1" --dry-run=client -o yaml | k apply -f - >/dev/null; }
existing_password() { k -n "$1" get secret "$2" -o jsonpath='{.data.password}' 2>/dev/null | base64 -d || true; }
apply_secret() { # <namespace> <name> <username> <password> [endpoint]
  local args=(--from-literal=username="$3" --from-literal=password="$4")
  [[ -z "${5:-}" ]] || args+=(--from-literal=endpoint="$5" --from-literal=port="$port")
  k -n "$1" create secret generic "$2" "${args[@]}" --dry-run=client -o yaml | k apply -f -
}

case "$mode" in
  azure)
    case "$engine" in
      postgres) host="$arg.postgres.database.azure.com" ;;
      mysql) host="$arg.mysql.database.azure.com" ;;
      mssql) host="$arg.database.windows.net" ;;
    esac
    namespace "$lab"
    pass="$(existing_password "$lab" "$arg-admin")"
    [[ -n "$pass" ]] || pass="Aa1-$(openssl rand -hex 16)"
    apply_secret "$lab" "$arg-admin" dbadmin "$pass" "$host"
    ;;
  local)
    namespace "$arg"
    namespace "$lab"
    pass="$(existing_password "$arg" "$engine-admin")"
    [[ -n "$pass" ]] || pass="Aa1-$(openssl rand -hex 16)"
    apply_secret "$arg" "$engine-admin" "$local_user" "$pass"
    apply_secret "$lab" "local-$engine-conn" "$local_user" "$pass" "$engine.$arg.svc.cluster.local"
    ;;
  *) echo "unknown mode: $mode (azure or local)" >&2; exit 1 ;;
esac
