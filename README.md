# Databases on Azure with Crossplane

Two self-service Kubernetes APIs that turn a few lines of YAML into working databases.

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
  firewallIPs:
    - 203.0.113.10
    - 198.51.100.7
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
- The Azure CLI, for the one-time Azure setup. Azure Cloud Shell works too.
- `sudo` access, to install Docker and the command line tools.

## Azure setup

Do this once.

**1. Resource group and providers.** Pick a region and keep it for every file in this repo. The examples use `dbplane` and `eastus2`.

```bash
az login
az account set --subscription "<subscription-id>"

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

You can run the lab on your Linux machine or on a remote VM.

**Host machine:** clone the repository and run every command below in it.

**Remote VM:** from your PC, push the repository to a VM that is in your SSH config, copy the credentials file across once, and run the commands below on the VM.

```bash
task push
```

By default this uses the SSH host alias `oracle-vm` and copies the repository to `~/crossplane-database` on the VM. You can override both. Replace `<VM_HOST>` and `<VM_DIR>` here and in every command below with your own SSH host alias and directory name:

```bash
VM_HOST=<VM_HOST> VM_DIR=<VM_DIR> task push
```

If Task is not installed on your PC, run the script directly with the same variables:

```bash
VM_HOST=<VM_HOST> VM_DIR=<VM_DIR> bash scripts/push-to-vm.sh
```

`task push` mirrors the project files, including deletions, and skips `.git/` and everything in `.pushignore`, which includes `secrets/`. Copy the Azure credentials file to the VM once, and later pushes leave it alone:

```bash
ssh <VM_HOST> 'mkdir -p <VM_DIR>/secrets'
scp secrets/credentials.json <VM_HOST>:<VM_DIR>/secrets/
```

Then connect to the VM and enter the project directory:

```bash
ssh <VM_HOST>
cd <VM_DIR>
```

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

Open `k8s/composite-resources/servers/postgres-public.yaml`. Set `location` to your region and `firewallIPs` to the public IP of the machine running the cluster, which this prints:

```bash
curl -s https://api.ipify.org
```

Add more addresses to the list to allow them too.

The server name becomes its public Azure address, `<name>.postgres.database.azure.com`, which has to be unique across all of Azure, so change `lefrancis-pg` if Azure rejects it.

```bash
task server:secret NAME=lefrancis-pg ENGINE=postgres
task server:apply FILE=postgres-public
task server:status
```

The server takes a few minutes to become Ready. MySQL and SQL Server work the same way with `mysql-public` and `mssql-public`.

**5. Create a database on it**

Wait until `task server:status` shows the server as Ready, then:

```bash
task request:apply FILE=azure-postgres
task request:verify REQUEST=azure-shop-pg
task request:secret SECRET=azure-shop-pg-credentials
```

`request:verify` logs in as the new user to the new database, which shows the server, the user and the database all exist. `request:secret` prints the credentials.

**6. Local databases, optional**

These run in the cluster, so they incur no Azure database charges and don't require an Azure account.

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
| `firewallIPs` | | IPs allowed in, one firewall rule each, required when public |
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

Set `access: private` on a PostgreSQL or MySQL server to place it inside a VNet with no public access. Run `task network:apply` first to create the VNet, a delegated subnet for each engine, and the private DNS zones. Set `location` in `k8s/networking/azure/vnet.yaml` to the same region as the servers. Private servers use these resources by default, or you can specify alternatives through the `network` fields. SQL Server only has public access disabled; it does not use VNet resources.

A private server can only be reached from within its VNet. The host or VM running the cluster must therefore have network access to that VNet for the cluster to create databases on it. Otherwise, you can only provision and delete the server.

## Result

`task show` after a full run: the local databases, the connections to every server, the Azure servers and the databases created on them.

![Output of task show](images/db-servers-and-databases.png)
