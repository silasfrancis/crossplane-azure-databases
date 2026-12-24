# Databases on Azure with Crossplane

Two small Kubernetes APIs that turn a few lines of YAML into working databases.

A **DatabaseServer** request creates an Azure PostgreSQL, MySQL or SQL Server server. An **AppDatabase** request creates a database, an application user and a Secret with the login details, on any server the cluster can reach, in Azure or in the cluster itself.

```yaml
apiVersion: db.lefrancis.org/v1alpha1
kind: DatabaseServer
metadata:
  name: lefrancis-pg
  namespace: db-lab
spec:
  engine: postgres
  location: eastus2
  firewallIP: 203.0.113.10
```

```yaml
apiVersion: db.lefrancis.org/v1alpha1
kind: AppDatabase
metadata:
  name: azure-shop-pg
  namespace: db-lab
spec:
  engine: postgres
  target: lefrancis-pg
  adminUser: dbadmin
```

## How it works

Both APIs are Crossplane composite resources. Each one has a definition (XRD) that describes the request and a composition, written as a Go template, that turns a request into real resources.

```
DatabaseServer  ->  Azure server + firewall rule + a provider-sql connection to it
AppDatabase     ->  database + user + credentials Secret, created through that connection
```

- The Upbound Azure providers create the servers, firewall rules and network resources.
- [provider-sql](https://github.com/crossplane-contrib/provider-sql) creates everything inside a server. One AppDatabase composition covers PostgreSQL, MySQL and SQL Server.
- A public DatabaseServer creates its own provider-sql connection, named after the server, so an AppDatabase reaches it with `target: <server name>`.
- The same AppDatabase works against databases running in the cluster. They are in `k8s/local` and are used for testing without Azure.

Inside a server, the database is named after the request and the user is `<name>-app`. The password is generated and written to the Secret `<name>-credentials`, which holds `username`, `password`, `endpoint` and `port`.

## Repository layout

```
Taskfile.yaml                 every command, see `task --list`
scripts/                      tool install, secret creation, verification, overview
kind/                         kind cluster config
images/                       the screenshot used below
secrets/                      your Azure credentials (git-ignored, create it yourself)
k8s/
  providers/azure/            Azure providers and the Azure credentials connection
  providers/sql/              provider-sql and the connections to the local databases
  functions/                  go-templating and auto-ready functions
  xrds/                       DatabaseServer and AppDatabase definitions
  compositions/               their compositions, plus the RBAC the server composition needs
  composite-resources/
    servers/                  DatabaseServer requests, public and private, per engine
    db-operations/            AppDatabase requests, local and Azure, per engine
  networking/azure/           VNet, subnets and private DNS zones for private servers
  local/                      PostgreSQL, MySQL and SQL Server StatefulSets for testing
  lab/                        the db-lab namespace
```

## Requirements

- A Linux machine with enough memory for kind and the databases you run. The local SQL Server alone needs 2 GB and an amd64 CPU.
- An Azure subscription.
- `sudo` access, to install Docker and the command line tools.

## Azure setup

Do this once.

**1. Resource group and providers.** Pick a region and keep it for every file in this repo. The examples use `dbplane` and `eastus2`.

```bash
az group create --name dbplane --location eastus2
for ns in Microsoft.DBforPostgreSQL Microsoft.DBforMySQL Microsoft.Sql Microsoft.Network; do
  az provider register --namespace $ns
done
```

**2. Service principal.** Give it Contributor on the resource group only.

```bash
az ad sp create-for-rbac --name crossplane-dbplane --role Contributor \
  --scopes /subscriptions/<subscription-id>/resourceGroups/dbplane
```

**3. Credentials file.** Create `secrets/credentials.json` in the root of this repo, filled in from the command's output. `clientId` is `appId`, `clientSecret` is `password` and `tenantId` is `tenant`.

```json
{
  "clientId": "<appId>",
  "clientSecret": "<password>",
  "subscriptionId": "<subscription-id>",
  "tenantId": "<tenant>"
}
```

`secrets/` is listed in `.gitignore` and `.pushignore`, so it is never committed and `task push` never copies it or deletes it. `task azure:credentials` loads the file into the cluster as the Secret `azure-credentials`. Keep this file on the machine that runs the cluster.

## Getting started

Run everything from the repo root on the Linux machine.

**1. Tools and cluster**

```bash
bash scripts/00-install-tools.sh     # docker, kubectl, kind, helm, task
task prereqs
task cluster:create
task crossplane:install
```

Log out and back in after the first Docker install so your user can reach the daemon.

**2. Crossplane pieces**

```bash
task sql:install
task api:install
```

**3. Azure**

```bash
task azure:install
task azure:credentials
task server:api
```

**4. Create a server**

Open `k8s/composite-resources/servers/postgres-public.yaml` and set `location` to your region and `firewallIP` to the public IP of the machine running the cluster (`curl -s https://api.ipify.org`). The server name becomes its public Azure address, `<name>.postgres.database.azure.com`, which has to be unique across all of Azure, so change `lefrancis-pg` if Azure rejects it.

```bash
task server:secret NAME=lefrancis-pg ENGINE=postgres
task server:apply FILE=postgres-public
task server:status
```

The server takes a few minutes to become Ready. MySQL and SQL Server work the same way with `mysql-public` and `mssql-public`.

**5. Create a database on it**

```bash
task request:apply FILE=azure-postgres
task request:verify REQUEST=azure-shop-pg
task request:secret SECRET=azure-shop-pg-credentials
```

`request:verify` logs in as the new user to the new database, which shows the server, the user and the database all exist. `request:secret` prints the credentials.

**6. Local databases, optional**

These run in the cluster, so they cost nothing and need no Azure account.

```bash
task local:secret ENGINE=postgres
task local:deploy ENGINE=postgres
task sql:providerconfig
task request:apply FILE=local-postgres
task request:verify REQUEST=shop-pg
```

Repeat the first two commands with `mysql` or `mssql` for the other engines. The matching request files are `local-mysql` and `local-mssql`.

**7. See everything**

```bash
task show
```

**8. Tear down**

```bash
task destroy
```

This deletes the requests first and waits, so Azure removes the servers, then deletes the networking resources, both namespaces and the kind cluster. Keep `secrets/credentials.json` and the cluster until it finishes, because Crossplane needs the credentials to delete the Azure resources. A server left behind keeps costing money.

## Request reference

**DatabaseServer**

| Field | Default | Notes |
|---|---|---|
| `engine` | | `postgres`, `mysql` or `mssql` |
| `location` | | Azure region |
| `resourceGroup` | `dbplane` | |
| `access` | `public` | `public` or `private` |
| `firewallIP` | | the one IP allowed in, required when public |
| `skuName` | `B_Standard_B1ms` | PostgreSQL and MySQL |
| `storageGb` | `32` | PostgreSQL and MySQL |
| `network.subnetRef`, `network.privateDnsZoneRef` | `dbplane-<engine>-subnet`, `dbplane-<engine>-dns` | private servers, `name` and optional `namespace` of the Crossplane resource |
| `serverApiVersion`, `firewallApiVersion` | `v1beta1` | override the Azure provider API version |

**AppDatabase**

| Field | Default | Notes |
|---|---|---|
| `engine` | `postgres` | `postgres`, `mysql` or `mssql` |
| `target` | `local-<engine>` | name of the server connection to use |
| `adminUser` | | PostgreSQL on Azure: the server admin, `dbadmin` |

PostgreSQL creates a Role and a Database owned by it. MySQL and SQL Server create a Database, a User and a Grant (`ALL` on MySQL, `CONTROL` on SQL Server).

## Private servers

Set `access: private` on a PostgreSQL or MySQL server to put it inside a VNet with no public access. Run `task network:apply` first to create the VNet, one delegated subnet per engine and the private DNS zones. A private server uses those by their default names, or any others through the `network` fields. SQL Server only has public access switched off, with no VNet resources.

A private server cannot be reached from outside its VNet, so the cluster cannot create databases on it. Private servers are for provisioning and deleting only.

## Limitations

- PostgreSQL lets every role connect to every database by default. A user created here can open other databases on the same server, although it owns only its own.
- The SQL Server database is created with a plain `CREATE DATABASE`, so its service tier is whatever Azure chooses by default.
- Azure server connections exist only for public servers, and only while the server exists.

## Result

`task show` after a full run: the local databases, the connections to every server, the Azure servers and the databases created on them.

![Output of task show](images/db-servers-and-databases.png)

## Working from another machine

If you edit on a PC and run the cluster on a VM, `task push` copies the project over SSH with rsync. It uses the SSH host alias `ovh-vm` by default. Set `VM_HOST` and `VM_DIR` to use another one. Files in `.pushignore` are never copied.
