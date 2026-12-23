#!/usr/bin/env bash
# Logs in as the request's app user, with the credentials Secret the request
# produced, and prints the user and database it landed in. A successful login
# proves the server is up and that the user and the database both exist.
# Works for postgres, mysql and mssql, local or Azure.
#
# Usage: bash scripts/verify-request.sh <kube-context> <namespace> <request-name>
set -euo pipefail

ctx="${1:?kube context}"
ns="${2:?namespace}"
name="${3:?request name}"
kind=appdatabases.db.lefrancis.org

k() { kubectl --context "$ctx" -n "$ns" "$@"; }

engine="$(k get "$kind" "$name" -o jsonpath='{.spec.engine}')"
target="$(k get "$kind" "$name" -o jsonpath='{.spec.target}')"
db="$(k get "$kind" "$name" -o jsonpath='{.status.databaseName}')"
secret="$(k get "$kind" "$name" -o jsonpath='{.status.secretName}')"
: "${db:?the request has no status yet, is it Ready?}"
local_target=false; [[ "${target:-local-$engine}" == local-* ]] && local_target=true

field() { k get secret "$secret" -o jsonpath="{.data.$1}" | base64 -d; }
host="$(field endpoint)"; port="$(field port)"; user="$(field username)"; pass="$(field password)"

case "$engine" in
  postgres)
    image=postgres:17
    mode=require; $local_target && mode=prefer
    run='psql "host=$DBHOST port=$DBPORT dbname=$DBNAME user=$DBUSER sslmode='"$mode"'" -c "select current_user, current_database()"' ;;
  mysql)
    image=mysql:8.4
    mode=REQUIRED; $local_target && mode=PREFERRED
    run='mysql -h "$DBHOST" -P "$DBPORT" -u "$DBUSER" --ssl-mode='"$mode"' -D "$DBNAME" -e "select current_user(), database()"' ;;
  mssql)
    image=mcr.microsoft.com/mssql-tools
    opt=-N; $local_target && opt=""
    run='/opt/mssql-tools/bin/sqlcmd -S "$DBHOST,$DBPORT" -U "$DBUSER" -d "$DBNAME" '"$opt"' -Q "select suser_name(), db_name()"' ;;
  *) echo "unknown engine: $engine" >&2; exit 1 ;;
esac

kubectl --context "$ctx" -n "$ns" run "verify-$RANDOM" --rm -i -q --restart=Never --image="$image" \
  --env="DBHOST=$host" --env="DBPORT=$port" --env="DBUSER=$user" --env="DBNAME=$db" \
  --env="PGPASSWORD=$pass" --env="MYSQL_PWD=$pass" --env="SQLCMDPASSWORD=$pass" \
  --command -- sh -c "$run" </dev/null
