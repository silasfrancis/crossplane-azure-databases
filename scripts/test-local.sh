#!/usr/bin/env bash
# Local checks for an AppDatabase request. The request must already be applied.
# Uses the Postgres admin (pod postgres-0) to look inside the server.
# The last check deletes the request.
#
# Usage: bash scripts/test-local.sh <kube-context> <namespace> <request-name>
set -uo pipefail

ctx="${1:?kube context}"
ns="${2:?namespace}"
name="${3:?request name}"
pg_ns="${PG_NS:-postgres}"
kind=appdatabases.db.lefrancis.org
failed=0

k() { kubectl --context "$ctx" -n "$ns" "$@"; }
admin() { kubectl --context "$ctx" -n "$pg_ns" exec postgres-0 -- sh -c "psql -U \"\$POSTGRES_USER\" -tAc \"$1\""; }
ok() { echo "PASS  $*"; }
bad() { echo "FAIL  $*"; failed=1; }
check() { if [[ "$1" == "$2" ]]; then ok "$3"; else bad "$3 (got '$1', want '$2')"; fi; }

echo "1. database and app user exist"
k wait --for=condition=Ready "$kind/$name" --timeout=120s >/dev/null || bad "request is not Ready"
db="$(k get "$kind" "$name" -o jsonpath='{.status.databaseName}')"
user="$(k get "$kind" "$name" -o jsonpath='{.status.username}')"
secret="$(k get "$kind" "$name" -o jsonpath='{.status.secretName}')"
check "$(admin "select count(*) from pg_database where datname='$db'")" 1 "database $db exists"
check "$(admin "select count(*) from pg_roles where rolname='$user'")" 1 "role $user exists"

echo "2. credentials Secret works"
if bash "$(dirname "$0")/verify-request.sh" "$ctx" "$ns" "$name" >/dev/null 2>&1; then
  ok "$user can log in to $db"
else
  bad "$user could not log in to $db"
fi

echo "3. delete the request (default deletion policy: Delete)"
k delete "$kind/$name" --wait=true --timeout=180s >/dev/null
for _ in $(seq 30); do
  [[ "$(admin "select count(*) from pg_database where datname='$db'")" == 0 ]] && break
  sleep 2
done
check "$(admin "select count(*) from pg_database where datname='$db'")" 0 "database $db dropped"
check "$(admin "select count(*) from pg_roles where rolname='$user'")" 0 "role $user dropped"
if k get secret "$secret" >/dev/null 2>&1; then bad "credentials Secret still exists"; else ok "credentials Secret removed"; fi

exit "$failed"
