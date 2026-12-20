#!/usr/bin/env bash
# Connects as the request's app user, using the credentials Secret the request produced,
# and prints who it is logged in as, which database it landed in, and the database list.
# Works for any Postgres server the request points at (local or Azure).
#
# Usage: ./scripts/verify-request.sh <kube-context> <namespace> <request-name> [sslmode]
#   sslmode defaults to "prefer"; use "require" for Azure.
set -euo pipefail

ctx="${1:?kube context}"
ns="${2:?namespace}"
name="${3:?request name}"
sslmode="${4:-prefer}"

k() { kubectl --context "$ctx" -n "$ns" "$@"; }

db="$(k get appdatabases.db.lefrancis.org "$name" -o jsonpath='{.status.databaseName}')"
secret="$(k get appdatabases.db.lefrancis.org "$name" -o jsonpath='{.status.secretName}')"
: "${db:?request has no status yet, is it Ready?}"
field() { k get secret "$secret" -o jsonpath="{.data.$1}" | base64 -d; }

host="$(field endpoint)"
port="$(field port)"
user="$(field username)"
pass="$(field password)"

k run "verify-$name" --rm -i --restart=Never --image=postgres:17 \
  --env="PGPASSWORD=$pass" --command -- \
  psql "host=$host port=$port dbname=$db user=$user sslmode=$sslmode" \
  -c 'select current_user, current_database();' -c '\l'
