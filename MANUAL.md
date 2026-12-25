# Cloud Foundry Genesis Kit Manual

The **Cloud Foundry Genesis Kit** deploys a single instance of Cloud Foundry. It is based on [cf-deployment][cf-deployment], the community standard deployment for Cloud Foundry.

## Table of Contents

- [Requirements](#requirements)
- [General Usage Guidelines](#general-usage-guidelines)
- [Features](#features)
  - [General Features](#general-features)
  - [Database Options](#database-options)
  - [Blobstore Options](#blobstore-options)
  - [Load Balancing Options](#load-balancing-options)
  - [Runtime Stack Options](#runtime-stack-options)
  - [Volume Service Options](#volume-service-options)
  - [Ubuntu Resolute Stemcells](#ubuntu-resolute-stemcells)
  - [OCFP Deployments](#ocfp-deployments)
  - [Custom and Upstream Features](#custom-and-upstream-features)
- [Feature Parameters](#feature-parameters)
  - [General Parameters](#general-parameters)
  - [Database Parameters](#database-parameters)
  - [Blobstore Parameters](#blobstore-parameters)
  - [HAProxy Parameters](#haproxy-parameters)
  - [Isolation Segment Parameters](#isolation-segment-parameters)
  - [OCFP Parameters](#ocfp-parameters)
- [Networking Configuration](#networking-configuration)
- [VM Sizing and Scaling](#vm-sizing-and-scaling)
- [Branding Configuration](#branding-configuration)
- [Cloud Configuration](#cloud-configuration)
- [Available Addons](#available-addons)
- [History](#history)

[cf-deployment]: https://github.com/cloudfoundry/cf-deployment

## Requirements

The Cloud Foundry Genesis Kit requires:

* BOSH DNS be available in the runtime config prior to deployment. Please
  refer to [bosh-deployment][bosh-deployment] for an example runtime config.

* A BOSH director deployed with Credhub. We recommend using the latest release of
  [bosh-genesis-kit][bosh-genesis-kit], as this will ensure everything is
  correctly configured.

[bosh-deployment]: https://github.com/cloudfoundry/bosh-deployment/blob/master/runtime-configs/dns.yml
[bosh-genesis-kit]: https://github.com/genesis-community/bosh-genesis-kit

## General Usage Guidelines

As per usual with Genesis kits, you will need a Genesis deployment repository
to contain your environment file. If you don't already have one from a previous
`cf` version, run `genesis init -k cf/<version>`, where <version> is replaced with
the current cf genesis kit version. If you have this already, you'll need to download
the latest copy of this kit via `genesis fetch-kit` from within that directory.

Once in the Genesis `cf` deployment repository, run `genesis new <env>` to
create a new env file, replacing `<env>` with your desired env. This will
walk you through a wizard that will populate the desired features and the
corresponding parameters.

Once you have an env file, you may want to manually change parameters or
features. The rest of this document covers how to modify your environment
files to make use of provided features.

## Features

In Genesis kits, features can be opted-in to on a per-environment basis by adding the `features` array to the environment file:
```
kit:
  features:
  - feature-a
  - feature-b
```

Using features is a way to configure the kit to suit the requirements of your specific deployment.

### General Features

- `compiled-releases` - Use pre-compiled releases to speed up initial deploy time (alias of upstream `cf-deployment/operations/use-compiled-releases`).
- `source-releases` - Deploy the kit's release overrides from source, so the director compiles them for its stemcell, in place of the kit's compiled releases. Windows cells are built from source releases as well.
- `small-footprint` - Use the minimal number of VMs and only 1 AZ to deploy CF.
- `enable-service-discovery` - Enables bosh-dns support on Diego cells.
- `app-autoscaler-integration` - Add a UAA client for the app autoscaler (must be deployed via [cf-app-autoscaler-genesis-kit](https://github.com/genesis-community/cf-app-autoscaler-genesis-kit)).
- `app-scheduler-integration` - Add a UAA client for the app scheduler, and a certificate that lets the router reach the scheduler over TLS (must be deployed via [scheduler-genesis-kit](https://github.com/genesis-community/scheduler-genesis-kit)).
- `prometheus-integration` - Configure CF to export to Prometheus (must be deployed via [prometheus-genesis-kit](https://github.com/genesis-community/prometheus-genesis-kit)).
- `bare` - Deploy _only_ the cf-deployment files without Genesis packaged best-practices applied.
- `migrated-v1-env` - Fix the database names after having migrated from v1 kit.
- `no-nats-tls` - Nats over TLS was not part of cf-deployment v12.45 but has been turned on by default unless using bare mode. Set this feature to disable it.
- `ssh-proxy-on-routers` - Moves the ssh-proxy from scheduler instance group to the router instance group, placing it on the edge network, and enabling scaling via scaling the routers.
- `no-tcp-routers` - Removes the tcp-router instance group and associated resource allocations for systems that don't need tcp routes.
- `uaa-admin-client` - Enables a UAA admin client for scripting/automation.
- `cflinuxfs3` - Restore support for cflinuxfs3 to Diego cells and isolation segments (by default, only cflinuxfs5 and cflinuxfs4 are installed).
- `cflinuxfs4-default` - Keep cflinuxfs4 as the default stack in place of cflinuxfs5. See [Runtime Stack Options](#runtime-stack-options).
- `use-jammy` - Deploy on the ubuntu-jammy stemcell instead of ubuntu-noble, and point silk-cni at the Jammy DNS address. We cannot combine it with `resolute`, with `compiled-releases`, or with `vendored-compiled-releases`, because the compiled releases are built for noble. Add `source-releases` so that the director compiles the releases from source. PVE is noble only, so the kit also refuses `use-jammy` on PVE.
- `resolute` - **Experimental.** Deploy on the ubuntu-resolute stemcell instead of ubuntu-noble. See [Ubuntu Resolute Stemcells](#ubuntu-resolute-stemcells).

### Database Options

Choose one of the following database options:

- `postgres-db` - Use an external PostgreSQL instance to host persistent data.
- `mysql-db` - Use an external MySQL instance to host persistent data.
- `local-mysql-db` - Use a MySQL database and deploy it on a VM as part of this deployment.
- `local-postgres-db` - Use a PostgreSQL database and deploy it on a VM as part of this deployment (default if no DB feature is specified and not using bare mode).
- `override-db-names` - When specifying `local-mysql-db` or `local-postgres-db` you can override the names of the databases that are created.

### Blobstore Options

- `aws-blobstore` - Use AWS S3 storage as external blobstore, via credentials.
- `aws-blobstore-iam` - Use AWS S3 storage as external blobstore, via IAM configuration.
- `minio-blobstore` - Use Minio S3-compatible storage as external blobstore.
- `stackit-blobstore` - Use STACKIT Object Storage as external blobstore.
- `azure-blobstore` - Use Azure blob storage as external blobstore.
- `gcp-blobstore` - Use GCS as external blobstore.
- `gcp-use-access-key` - **Removed.** This used to select Google storage access key and secret in place of service account credentials. cf-deployment dropped `use-gcs-blobstore-access-key.yml` in v59.0.0, when the external blobstore moved off the fog library onto storage-cli, whose GCS provider accepts only a service account JSON key. An environment still carrying the feature fails to render with an explanation. Use `gcp-blobstore` on its own and populate the `gcs_service_account_json_key` credential.
- `blobstore-suffix` - Include the blobstore bucket suffix with a dash separator (e.g., `prefix-app-packages-suffix`).
- `no-blobstore-suffix` - Remove the blobstore bucket suffix entirely (e.g., `prefix-app-packages` instead of `prefix-app-packages-suffix`). This is the default.

### Load Balancing Options

- `haproxy` - Deploy an HAProxy loadbalancer in front of CF.
- `no-haproxy` (alias `external-lb`) - Skip HAProxy and expose the routers
  for an external load balancer. (`omit-haproxy` is a deprecated alias.)
- `tls` - Configure HAProxy to use TLS.
- `self-signed` - Generate self-signed certs for HAProxy.

The HAProxy default is IaaS-aware: on `aws`, `gcp`, and `azure` the platform
load balancer is assumed to front the routers, so HAProxy defaults to off
unless the environment file lists `haproxy` explicitly. On all other IaaSes
HAProxy is deployed by default unless the environment file lists `no-haproxy`
(or `external-lb`). Listing both `haproxy` and an opt-out flag is an error.

### Runtime Stack Options

- `cflinuxfs3` - Add support for the cflinuxfs3 (Ubuntu 18.04 LTS) stack.
- `cflinuxfs4-default` - Make cflinuxfs4 (Ubuntu 22.04 LTS) the default stack instead of cflinuxfs5. The feature applies upstream's `set-cflinuxfs4-default-stack.yml`, which sets both the default stack and the Docker staging stack to cflinuxfs4.

Every Linux Diego cell and every isolation segment cell offers both cflinuxfs5 (Ubuntu 24.04 LTS) and cflinuxfs4 (Ubuntu 22.04 LTS), and cflinuxfs5 is the default. The kit gives both stacks the same trusted CAs. Those are the OCFP org and database CAs, the Blacksmith CA when the exodus store holds one, and the `additional_trusted_certs` of each isolation segment.

Upgrading from a kit built on cf-deployment v60 or earlier moves the default stack from cflinuxfs4 to cflinuxfs5, and the new default applies to apps that we create after the upgrade. Cloud Controller records an app's stack when the app is created, so the apps we already run keep cflinuxfs4, and restaging them doesn't change that. Docker apps don't record a stack at all, so this applies only to buildpack apps. A docker app runs from its image, and the Docker staging stack only picks the container that stages it. A new app that we push without naming a stack lands on cflinuxfs5. That includes the new app that a blue-green deploy pushes under a fresh name, so the first blue-green deploy after the upgrade moves that app to cflinuxfs5. A rolling or canary push reuses the same app, so it keeps the stack that app already has. We move an existing app ourselves with `cf push APP -s cflinuxfs5`. If our apps aren't ready for Ubuntu 24.04, we add `cflinuxfs4-default` to the environment's features before we upgrade, and new apps keep landing on cflinuxfs4.

### Volume Service Options

- `nfs-volume-services` - Alias of `cf-deployment/operations/enable-nfs-volume-service`
- `nfs-ldap` - Use LDAP to access NFS volume services (requires `nfs-volume-services` feature)
- `nfs-ldap-tls` - Use LDAP over TLS to access NFS volume services, which implies `nfs-ldap` (requires `nfs-volume-services` feature)
- `smb-volume-services` - Enable SMB volume service broker capabilities
- `juicefs-volume-services` - Put the JuiceFS volume driver on the Diego cells, so that apps can bind volumes from a JuiceFS environment

In an OCFP environment, `nfs-volume-services` on its own deploys the NFS broker and the Diego cell driver with no LDAP settings at all. When we add `nfs-ldap` or `nfs-ldap-tls`, the kit reads the LDAP connection from the `nfs/ldap` secret under the environment's Vault path, and that secret must hold the `user`, `pass`, `host`, `port`, `proto`, `fqdn`, and `ca` keys.

Under OCFP, `nfs-ldap-tls` means the same thing as `nfs-ldap`. The kit always gives the drivers the secret's `ca` key as the LDAP server's CA, so both features connect over TLS, and neither one generates a CA of its own. Outside OCFP the two differ. There, `nfs-ldap` trusts the CA in the `ldap_server_ssl` CredHub credential, and `nfs-ldap-tls` trusts the `nfs-ldap-ca-cert` CA that the kit generates, unless `params.nfs-ldap-ca-cert` supplies one.

Earlier releases turned LDAP on for every OCFP environment that enabled `nfs-volume-services`. An OCFP environment that relies on NFS LDAP must therefore add `nfs-ldap` or `nfs-ldap-tls` to its features before it upgrades, or the Diego cells lose their LDAP settings on the next deploy.

Earlier releases also generated the `nfs-ldap-ca-cert` CA for an OCFP environment with `nfs-ldap-tls`, even though no cell trusted it. The kit no longer declares that variable, and BOSH does not delete credentials on its own, so the old CA stays in CredHub after the upgrade. Nothing reads it, and we can delete it once the new kit has deployed.

The `juicefs-volume-services` feature needs a JuiceFS environment on the same BOSH director that runs the juicefs kit's `cf-volume-service` feature. The JuiceFS deploy uploads the `juicefs-ocfp` release, and its exodus data gives this kit the release version and the link that the driver mounts through. The driver lands on the `diego-cell` group and on every isolation segment.

We deploy in this order. First we deploy CF without the feature, because the JuiceFS environment reads the exodus data of CF. Then we deploy the JuiceFS environment, which registers its broker. Last we add the feature to CF and deploy again, which restarts every cell. After that, `genesis <juicefs-env> do acceptance` checks a bound volume from end to end.

These params adjust the feature.

| Param | Default | Purpose |
|-------|---------|---------|
| `juicefs_deployment_env` | This environment's name | The JuiceFS environment |
| `juicefs_deployment_type` | `juicefs` | The deployment type of the JuiceFS environment |
| `juicefs_release_version` | The version in the JuiceFS exodus data | The version of the `juicefs-ocfp` release |
| `juicefs_driver_port` | `7593` | The port that the driver listens on in each cell |
| `juicefs_cell_instance_groups` | None | A list of extra cell groups, such as `diego-cell-b`, that take the driver as well |

### Windows Support Options

- `windows-diego-cells` - Adds Windows Diego cell functionality.

### Multi-Tenant Options

- `isolation-segments` - Enables usage of [isolation segments](https://docs.cloudfoundry.org/adminguide/routing-is.html#overview) using minimal configuration. Supports the nfs-volume-services, nfs-ldap, nfs-ldap-tls, smb-volume-services, and juicefs-volume-services features.

Upgrading from an earlier release changes the segment cells in two ways, and each one brings them in line with the main Diego cells. Outside OCFP, segment cells under `nfs-ldap` now trust the `ldap_server_ssl` CA, so their NFS drivers move to TLS on the next deploy. Under OCFP, segment cells now receive the trusted CAs themselves, where earlier releases handed them the unevaluated Vault lookup as text. Two combinations that used to fail the manifest merge now deploy. These are OCFP segments with no trusted CA, and non-OCFP segments with `nfs-ldap-tls`.

### Ubuntu Resolute Stemcells

The kit deploys Cloud Foundry on ubuntu-noble stemcells unless we ask for something else. Adding the `resolute` feature moves every instance group onto ubuntu-resolute.

```yaml
kit:
  features:
  - resolute

params:
  stemcell_version: "0.184"
```

The feature is experimental. cf-deployment has not been validated on resolute, and its tracking issue ([cloudfoundry/cf-deployment#1374](https://github.com/cloudfoundry/cf-deployment/issues/1374)) shows no CATS run on resolute upstream. We should treat Diego cells in particular as untested until a deployment has passed its smoke tests. We recommend trying it in a canary environment before we point anything real at it.

The feature sets the stemcell `os` to `ubuntu-resolute`, and `stemcell_version` still selects the version, which defaults to `latest`. We pin it to a resolute version such as `"0.184"`, so that the environment stays on a known resolute build when a newer resolute stemcell is uploaded. The feature wins over the noble stemcell that the `ocfp` feature forces on PVE, so the same two lines work there. Because the feature owns the stemcell os, an environment that sets `params.stemcell_os` to anything else is refused. An environment that sets `params.stemcell_os` to `ubuntu-resolute` without the feature is also refused.

cf-deployment limits its `bpm`, `loggregator_agent`, `forwarder_agent`, `loggr-syslog-agent`, and `prom_scraper` addons to a list of stemcell operating systems, and bosh would skip all five on resolute VMs. The feature adds `ubuntu-resolute` to each of those lists.

The feature also swaps cf-deployment's `garden-runc` release for `1.105.0+fivetwenty.1`, a build of garden-runc v1.105.0 that differs from the upstream release only in the garden job's AppArmor profile. Ubuntu 26.04 stacks a container's AppArmor label on unconfined, and the stock `garden-default` profile then denies signals and `ps` between processes in the same container, so a shell cannot kill its own children and a supervisor cannot stop the process it started. The patched profile allows those operations inside the container and leaves the handling of signals from outside it unchanged. Environments that do not use the feature keep the stock release. Because the build stands in for one upstream version, the feature refuses to render against a cf-deployment tree that pins any other garden-runc version, including one that a `cf-deployment-version-*` feature selects. The upstream fix is [cloudfoundry/garden-runc-release#421](https://github.com/cloudfoundry/garden-runc-release/pull/421), and we will drop the swap once an upstream release carries it.

Almost no release that cf-deployment uses has a resolute-compiled tarball, so a resolute deployment compiles its releases from source on the director. The first deploy takes a long time as a result, because every compilation VM is built from the resolute stemcell and has to compile diego, capi, routing, and the rest from scratch. Later deploys reuse the compiled packages.

Before the first deploy we need to do two things on the director.

- Upload the resolute stemcell to the director that deploys CF, since both the compilation VMs and the instances need it.

- Make sure the director's runtime config carries bosh-dns 1.39.31 or later. Earlier bosh-dns releases do not run on resolute, and every instance would fail to start without it.

The feature refuses to render together with `compiled-releases`, `vendored-compiled-releases`, or `windows-diego-cells`. The compiled-release files pin tarballs built for ubuntu-noble, and there is no resolute stemcell for Windows cells.

Two known issues come with the move to resolute.

- Apps built with bun 1.3.12 or later crash on resolute Diego cells. The resolute stemcell runs Linux kernel 7.0, and those bun releases crash on it when the container runtime starts them with `runc exec` ([oven-sh/bun#31832](https://github.com/oven-sh/bun/issues/31832)). Until bun ships a fix, we pin such apps to bun 1.3.11 or keep them on noble cells.

- Resolute does not ship runit, so the `chpst` command is missing. A job whose start script drops privileges with `chpst` hangs on resolute, and we have to switch it to `setpriv` or bpm before its release can run there.

### OCFP Deployments

As an alternative to customizable general CF deployments, this kit provides an `ocfp` (Opensource Cloud Foundry Platform) feature, which is a _very opinionated_ specific deployment. It provides a curated deployment experience with sane defaults and optimizations for each IaaS.

Features supported in OCFP deployments:

- `internal-blobstore` - Instead of using an external blobstore (default), make an internal blobstore instance.
- `internal-db` - Instead of using an external Postgres database, deploy an internal database instance.

### Custom and Upstream Features

In addition to the bundled features that this kit exposes, you can also include any ops files contained in the upstream [cf-deployment](https://github.com/cloudfoundry/cf-deployment) by referencing them via:
```
kit:
  features:
  - cf-deployment/path/to/file # omit .yml suffix
```

Caveat: Not all features are compatible with this kit, and features are applied in order, so ordering may matter.

The `cf-deployment-version-<version>` feature renders against a different upstream cf-deployment than the one this kit vendors. The kit fetches that release from GitHub at render time and swaps it in for its own `cf-deployment/` tree. Every external blobstore feature in this kit configures Cloud Controller for storage-cli, which cf-deployment adopted in v59.0.0, so an environment with an external blobstore can only name v59.0.0 or later. An older tree still wires `fog_connection` onto every bucket, and the kit refuses to render it rather than hand BOSH a manifest with a `((fog_connection))` variable that nothing defines.

## Feature Parameters

### General Parameters

The following params are always included:

| param | description | default |
| --- | --- | --- |
| `cf_core_network` | What network should be used for CF core-components? | `cf-core` |
| `cf_edge_network` | What network should be used for CF edge-components? | `cf-edge` |
| `cf_runtime_network` | What network should be used for CF runtime-components? | `cf-runtime` |
| `base_domain` | What is the base domain for this Cloud Foundry? | |
| `system_domain` | What is the system domain for this Cloud Foundry? | `system.<base_domain>` |
| `apps_domain` | What is the apps domain for this Cloud Foundy? | `run.<system-domain>` |
| `identity_support_address` | Identity support address | `"https://github.com/genesis-community/cf-genesis-kit"` |
| `identity_description` | Identity description | `"Use 'genesis info' on environment file for more details"` |

### Database Parameters

These params need to be set when using external databases:

#### `mysql-db` - External MySQL Parameters

| param | description | default |
| --- | --- | --- |
| `external_db_host` | The default host for your MySQL db | |
| `external_db_port` | The default for your external MySQL db | `3306` |
| `external_db_password` | The password for the external MySQL db | `((external_db_password))` (Credhub lookup) |
| `uaadb_name` | The name of the UAA Database | `uaadb` |
| `uaadb_host` | The host of the external UAA database | `external_db_host` |
| `uaadb_port` | The port of the external UAA database | `external_db_port` |
| `uaadb_user` | The UAA database used | `uuaadmin` |
| `uaadb_password` | The UAA database password | `external_db_password` |
| `ccdb_name` | The name of the Cloud Controller database | `ccdb` |
| `ccdb_host` | The host of the external Cloud Controller database | `external_db_host` |
| `ccdb_port` | The port of the external Cloud Controller database | `external_db_port` |
| `ccdb_user` | The Cloud Controller database user | `ccadmin` |
| `ccdb_password` | The Cloud Controller database password | `external_db_password` |
| `diegodb_name` | The name of the Diego Database | `diegodb` |
| `diegodb_host` | The host of the external Diego database | `external_db_host` |
| `diegodb_port` | The port of the external Diego database | `external_db_port` |
| `diegodb_user` | The Diego database used | `diegoadmin` |
| `diegodb_password` | The Diego database password | `external_db_password` |
| `policyserverdb_name` | The name of the Network Policy database | `policyserverdb` |
| `policyserverdb_host` | The host of the external Network Policy database | `external_db_host` |
| `policyserverdb_port` | The port of the external Network Policy database | `external_db_port` |
| `policyserverdb_user` | The Network Policy database used | `policyserveradmin` |
| `silkdb_name` | The name of the Silk Database | `silkdb` |
| `silkdb_host` | The host of the external Silk database | `external_db_host` |
| `silkdb_port` | The port of the external Silk database | `external_db_port` |
| `silkdb_user` | The Silk database used | `silkadmin` |
| `silkdb_password` | The Silk database password | `external_db_password` |
| `routingapidb_name` | The name of the Routing API database | `routingapidb` |
| `routingapidb_host` | The host of the external Routing API database | `external_db_host` |
| `routingapidb_port` | The port of the external Routing API database | `external_db_port` |
| `routingapidb_user` | The Routing API database used | `routingapiadmin` |
| `routingapidb_password` | The Routing API database password | `external_db_password` |
| `locketdb_name` | The name of the Locket database | `locketdb` |
| `locketdb_host` | The host of the external Locket database | `external_db_host` |
| `locketdb_port` | The port of the external Locket database | `external_db_port` |
| `locketdb_user` | The Locket database used | `locketadmin` |
| `locketdb_password` | The Locket database password | `external_db_password` |
| `credhubdb_name` | The name of the Credhub database | `credhubdb` |
| `credhubdb_host` | The host of the external Credhub database | `external_db_host` |
| `credhubdb_port` | The port of the external Credhub database | `external_db_port` |
| `credhubdb_user` | The Credhub database used | `credhubadmin` |
| `credhubdb_password` | The Credhub database password | `external_db_password` |

#### `postgres-db` - External PostgreSQL Parameters

| param | description | default |
| --- | --- | --- |
| `external_db_host` | The external host for your PostgreSQL db | |
| `external_db_port` | The port for your external PostgreSQL db | `5432` |
| `external_db_password` | The password for the external PostgreSQL db | `((external_db_password))` (Credhub lookup) |
| `uaadb_name` | The name of the UAA Database | `uaadb` |
| `uaadb_host` | The host of the external UAA database | `external_db_host` |
| `uaadb_port` | The port of the external UAA database | `external_db_port` |
| `uaadb_user` | The UAA database used | `uuaadmin` |
| `uaadb_password` | The UAA database password | `external_db_password` |
| `ccdb_name` | The name of the Cloud Controller database | `ccdb` |
| `ccdb_host` | The host of the external Cloud Controller database | `external_db_host` |
| `ccdb_port` | The port of the external Cloud Controller database | `external_db_port` |
| `ccdb_user` | The Cloud Controller database user | `ccadmin` |
| `ccdb_password` | The Cloud Controller database password | `external_db_password` |
| `diegodb_name` | The name of the Diego Database | `diegodb` |
| `diegodb_host` | The host of the external Diego database | `external_db_host` |
| `diegodb_port` | The port of the external Diego database | `external_db_port` |
| `diegodb_user` | The Diego database used | `diegoadmin` |
| `diegodb_password` | The Diego database password | `external_db_password` |
| `policyserverdb_name` | The name of the Network Policy database | `policyserverdb` |
| `policyserverdb_host` | The host of the external Network Policy database | `external_db_host` |
| `policyserverdb_port` | The port of the external Network Policy database | `external_db_port` |
| `policyserverdb_user` | The Network Policy database used | `policyserveradmin` |
| `silkdb_name` | The name of the Silk Database | `silkdb` |
| `silkdb_host` | The host of the external Silk database | `external_db_host` |
| `silkdb_port` | The port of the external Silk database | `external_db_port` |
| `silkdb_user` | The Silk database used | `silkadmin` |
| `silkdb_password` | The Silk database password | `external_db_password` |
| `routingapidb_name` | The name of the Routing API database | `routingapidb` |
| `routingapidb_host` | The host of the external Routing API database | `external_db_host` |
| `routingapidb_port` | The port of the external Routing API database | `external_db_port` |
| `routingapidb_user` | The Routing API database used | `routingapiadmin` |
| `routingapidb_password` | The Routing API database password | `external_db_password` |
| `locketdb_name` | The name of the Locket database | `locketdb` |
| `locketdb_host` | The host of the external Locket database | `external_db_host` |
| `locketdb_port` | The port of the external Locket database | `external_db_port` |
| `locketdb_user` | The Locket database used | `locketadmin` |
| `locketdb_password` | The Locket database password | `external_db_password` |
| `credhubdb_name` | The name of the Credhub database | `credhubdb` |
| `credhubdb_host` | The host of the external Credhub database | `external_db_host` |
| `credhubdb_port` | The port of the external Credhub database | `external_db_port` |
| `credhubdb_user` | The Credhub database used | `credhubadmin` |
| `credhubdb_password` | The Credhub database password | `external_db_password` |

#### `override-db-names` - Database Name Override Parameters

| param | description | default |
| --- | --- | --- |
| `uaadb_name` | Name of the UAA database | `uuadb` |
| `uaadb_user` | Name of the UAA database user | `uuaadmin` |
| `ccdb_name` | Name of the Cloud Controller database | `ccdb` |
| `ccdb_user` | Name of the Cloud Controller database user | `ccadmin` |
| `diegodb_name` | Name of the Diego database | `diegodb` |
| `diegodb_user` | Name of the Diego database user | `diegoadmin` |
| `policyserverdb_name` | Name of the Network Policy database | `policyserverdb` |
| `policyserverdb_user` | Name of the Network Policy database user | `policyserveradmin` |
| `silkdb_name` | Name of the Silk database | `silkdb` |
| `silkdb_user` | Name of the Silk database user | `silkadmin` |
| `routingapidb_name` | Name of the Routing API database | `routingapidb` |
| `routingapidb_user` | Name of the Routing API database user | `routingapiadmin` |
| `locketdb_name` | Name of the Locket database | `locketdb` |
| `locketdb_user` | Name of the Locket database user | `locketadmin` |
| `credhubdb_name` | Name of the Credhub database | `credhubdb` |
| `credhubdb_user` | Name of the Credhub database user | `credhubadmin` |

### Blobstore Parameters

#### `aws-blobstore/aws-blobstore-iam` - AWS Blobstore Parameters

| param | description | default |
| --- | --- | --- |
| `blobstore_s3_region` | The S3 region of the blobstore | |
| `blobstore_s3_host_style` | Address buckets in virtual-host style rather than path style. The fog client this replaced always used virtual-host style, and storage-cli defaults to path style. | `false` |
| `blobstore_bucket_prefix` | Prefix for the path where blobs are stored in the bucket | `"$GENESIS_ENVIRONMENT-$GENESIS_TYPE"` |
| `blobstore_bucket_suffix` | Suffix for the path where blobs are stored in the bucket | `"((cc_director_key))"` |
| `blobstore_app_packages_directory` | Directory for the app packages | `blobstore_bucket_prefix` + `"-app-packages-"` + `blobstore_bucket_suffix` |
| `blobstore_buildpacks_directory` | Directory for the app packages | `blobstore_bucket_prefix` + `"-buildpacks-"` + `blobstore_bucket_suffix` |
| `blobstore_droplets_directory` | Directory for the app packages | `blobstore_bucket_prefix` + `"-droplets-"` + `blobstore_bucket_suffix` |
| `blobstore_resources_directory` | Directory for the app packages | `blobstore_bucket_prefix` + `"-resources-"` + `blobstore_bucket_suffix` |

#### `minio-blobstore` - Minio Blobstore Parameters

| param | description | default |
| --- | --- | --- |
| `blobstore_minio_host` | The hostname of the Minio endpoint of the blobstore, on its own and without a protocol. This replaces `blobstore_minio_endpoint`, which storage-cli has no way to accept. | |
| `blobstore_minio_port` | The port the Minio endpoint listens on | `9000` |
| `blobstore_minio_use_ssl` | Reach the endpoint over https | `true` |
| `blobstore_minio_ssl_verify_peer` | Verify the endpoint certificate against the VM's system trust store. storage-cli has no CA parameter, so a private CA has to arrive through the os-conf `ca_certs` runtime config. | `true` |
| `blobstore_minio_host_style` | Address buckets in virtual-host style rather than path style | `false` |
| `blobstore_minio_region` | The region used to sign requests. Minio ignores it, but the signing algorithm does not. | `us-east-1` |
| `blobstore_bucket_prefix` | Prefix for the path where blobs are stored in the bucket | `"$GENESIS_ENVIRONMENT-$GENESIS_TYPE"` |
| `blobstore_bucket_suffix` | Suffix for the path where blobs are stored in the bucket | `"((cc_director_key))"` |
| `blobstore_app_packages_directory` | Directory for the app packages | `blobstore_bucket_prefix` + `"-app-packages-"` + `blobstore_bucket_suffix` |
| `blobstore_buildpacks_directory` | Directory for the app packages | `blobstore_bucket_prefix` + `"-buildpacks-"` + `blobstore_bucket_suffix` |
| `blobstore_droplets_directory` | Directory for the app packages | `blobstore_bucket_prefix` + `"-droplets-"` + `blobstore_bucket_suffix` |
| `blobstore_resources_directory` | Directory for the app packages | `blobstore_bucket_prefix` + `"-resources-"` + `blobstore_bucket_suffix` |

#### `stackit-blobstore` - STACKIT Blobstore Parameters

| param | description | default |
| --- | --- | --- |
| `blobstore_s3_host` | The hostname of the STACKIT Object Storage endpoint, on its own and without a protocol. This replaces `blobstore_s3_endpoint`, which storage-cli has no way to accept. An OCFP bloc derives it from the region and needs no value here. | |
| `blobstore_s3_region` | The region of the blobstore | |
| `blobstore_s3_port` | The port the endpoint listens on | `443` |
| `blobstore_s3_use_ssl` | Reach the endpoint over https | `true` |
| `blobstore_s3_ssl_verify_peer` | Verify the endpoint certificate against the VM's system trust store. storage-cli has no CA parameter, so a private CA has to arrive through the os-conf `ca_certs` runtime config. | `true` |
| `blobstore_s3_host_style` | Address buckets in virtual-host style rather than path style. This replaces `blobstore_s3_path_style`, which is the same setting read the other way round. | `false` |
| `blobstore_bucket_prefix` | Prefix for the path where blobs are stored in the bucket | `"$GENESIS_ENVIRONMENT-$GENESIS_TYPE"` |
| `blobstore_bucket_suffix` | Suffix for the path where blobs are stored in the bucket | `"((cc_director_key))"` |
| `blobstore_app_packages_directory` | Directory for the app packages | `blobstore_bucket_prefix` + `"-app-packages-"` + `blobstore_bucket_suffix` |
| `blobstore_buildpacks_directory` | Directory for the app packages | `blobstore_bucket_prefix` + `"-buildpacks-"` + `blobstore_bucket_suffix` |
| `blobstore_droplets_directory` | Directory for the app packages | `blobstore_bucket_prefix` + `"-droplets-"` + `blobstore_bucket_suffix` |
| `blobstore_resources_directory` | Directory for the app packages | `blobstore_bucket_prefix` + `"-resources-"` + `blobstore_bucket_suffix` |

#### `azure-blobstore` - Azure Blobstore Parameters

| param | description | default |
| --- | --- | --- |
| `azure_environment` | What is environment where this blobstore exists? | `AzureCloud` |
| `blobstore_bucket_prefix` | Prefix for the path where blobs are stored in the bucket | `"$GENESIS_ENVIRONMENT-$GENESIS_TYPE"` |
| `blobstore_bucket_suffix` | Suffix for the path where blobs are stored in the bucket | `"((cc_director_key))"` |
| `blobstore_app_packages_directory` | Directory for the app packages | `blobstore_bucket_prefix` + `"-app-packages-"` + `blobstore_bucket_suffix` |
| `blobstore_buildpacks_directory` | Directory for the app packages | `blobstore_bucket_prefix` + `"-buildpacks-"` + `blobstore_bucket_suffix` |
| `blobstore_droplets_directory` | Directory for the app packages | `blobstore_bucket_prefix` + `"-droplets-"` + `blobstore_bucket_suffix` |
| `blobstore_resources_directory` | Directory for the app packages | `blobstore_bucket_prefix` + `"-resources-"` + `blobstore_bucket_suffix` |

### HAProxy Parameters

#### `haproxy` - Basic HAProxy Parameters

| param | description | default |
| --- | --- | --- |
| `internal_only_domains` | Internal only domains | `[]` |
| `trusted_domain_cidrs` | Trusted cidrs | `~` |
| `haproxy_instances` | How many haproxy instances? | 2 |
| `haproxy_vm_type` | The vm type in cloud-config for haproxy | `haproxy` |
| `cf_lb_network` | What network should haproxy be deployed to? | `cf_edge_network` or `default` |
| `haproxy_ips` | What static ips should be used for haproxy | |
| `availability_zones` | What azs should haproxy be deployed to? | `[z1, z2, z3]` |

#### `haproxy` + `small-footprint` - HAProxy Small Footprint Parameters

| param | description | default |
| --- | --- | --- |
| `haproxy_instances` | How many haproxy instances? | 1 |

#### `haproxy` + `tls` - HAProxy TLS Parameters

| param | description | default |
| --- | --- | --- |
| `disable_tls_10` | Disable TLS 1.0? | `true` |
| `disable_tls_11` | Disable TLS 1.1? | `true` |

#### `ocfp` - HAProxy Service Route Parameters

`params.ocfp_haproxy_service_routes` host-routes non-CF service UIs (e.g.
SHIELD, Grafana, Doomsday, Concourse) through the CF haproxy, so they can
share its public IP and TLS termination instead of needing their own.
Requires the `haproxy` feature (an OCFP deployment enables it by default on
most IaaSes) and generates a dynamic ops file with a host-ACL frontend rule,
a dedicated backend, and a SAN entry on the haproxy cert for each route.

Also requires the `self-signed` feature: each route hostname is added as a
SAN on the `haproxy_ssl` cert, and this kit cannot add SANs to an
operator-provided cert. If you bring your own haproxy cert, add the route
hostnames to it yourself and do not set this param.

| param | description | default |
| --- | --- | --- |
| `hostname` | The Host header to match and route (also added as a SAN on the haproxy cert) | *required* |
| `backend` | The IP or hostname of the backend service | *required* |
| `port` | The backend port (1-65535) | `443` |
| `ssl` | `noverify` re-encrypts to the backend without verifying its certificate; `none` speaks plain HTTP to the backend | `noverify` |

```yaml
params:
  ocfp_haproxy_service_routes:
  - hostname: shield.example.com
    backend: 10.0.0.20
    port: 443
    ssl: noverify
  - hostname: grafana.example.com
    backend: 10.0.0.21
    port: 8080
    ssl: none
```

`ssl: verify` (validating the backend's certificate against a CA bundle) is
not supported yet -- it would require plumbing a CA bundle to the haproxy
job, which no route in this feature currently configures.

### Windows Diego Cell Parameters

#### `windows-diego-cells` - Windows Diego Cell Parameters

| param | description | default |
| --- | --- | ---- |
| `windows_diego_cell_vm_type` | Windows Diego cell VM Type | `small-highmem` |
| `windows_diego_cell_instances`| Windows Diego Cell Instance Count | `1` |

### Isolation Segment Parameters

#### `isolation-segments` - Isolation Segment Parameters

| param           | description                                                       | default |
| --------------- | ----------------------------------------------------------------- | ------- |
| `name`          | (required) Name of the isolation segment for cloud foundry        | |
| `azs`           | Availability zones network configuration                          | `[ z1, z2]` <sup>[1]</sup> |
| `instances`     | Amount of VM instances to be created                              | `1` |
| `vm_type`       | VM Type to be applied                                             | `small-highmem` <sup>[2]</sup> |
| `vm_extensions` | Extensions to be added to the created VM's                        | `[ 100GB_ephemeral_disk ]` |
| `network_name`  | Name of the network that VM's will be created with                | `default` <sup>[3]</sup> |
| `stemcell`      | Name of the stemcell to be used                                   | `default` |
| `tag`           | Name of the rep placement tag                                     | same as `name` param |
| `tags`          | List of rep placement tags (optional: overrides `tag` and `name`) | |
| `additional_trusted_certs` | List of additional trusted certs (optional)            | |

`[1]` The default azs are [z1,z2] unless migrating from cf kit v1.x, in
which case the default azs are [z1,z2,z3], or if the scale-to-single-az
feature is in use, in which case the default azs are [z1]. Setting
`params.availability_zones` will override the default availability zones
deployment-wide.

`[2]` The default vm_type for all diego-cell based instance groups can be
done by specifying `param.diego_cell_vm_type`

`[3]` The network name defaults to the `params.cf_runtime_network` when
using not using the base feature or if explicitly using the
partitioned-network feature. If that parameter is not specified, it
defaults to `cf-runtime`.

### OCFP Parameters

#### `ocfp` - OCFP Parameters

| param            | description                                                       | default |
| ---------------- | ----------------------------------------------------------------- | ------- |
| `ocfp_env_scale` | Deployment scale - 'dev' or 'prod'                               | `dev` |
| `router-ssl-path`| Path to the user provided certificate and key                     | will use a generated self-signed certificate |
| `split-network`  | Split network into core, edge, tcp-edge, runtime and db           | All VMs are in same network |

## Networking Configuration

The Cloud Foundry Genesis Kit makes some assumptions about how
your networking has been set up, in cloud-config. A lot of these
assumptions are based on the requirements of static IPs in order
to wire things up properly.

We define four networks, which serve to isolate components at
least into easily firewalled CIDR ranges:

- **cf-core** - Contains core components of the apparatus of Cloud Foundry, namely the Cloud Controller API, log subsystem,
  NATS, UAA, etc. If it doesn't fit into a more specific network, it goes in core.

- **cf-edge** - A more exposed network, for components that directly receive traffic from the outside world, including the
  gorouter VMs that facilitate SSH / HTTP(S) traffic.

- **cf-db** - A (very small) network that contains just the internal PostgreSQL node, if the `local-db` feature has been
  activated.

- **cf-runtime** - Usually the largest network, _runtime_ contains all of the Diego Cells. Sequestering it into its own
  CIDR "subnet" allows firewall administrators to more aggressively firewall around running applications, to ensure
  that they cannot interact with core parts of the Cloud Foundry where they have no business.

These networks may be physically discrete, or they may be "soft"
segregation in a larger network (i.e. a /20 being carved up into
several /24 "networks").

Note: if using the `bare` feature, you will have a flat network model as
defined in upstream `cf-deployments`, defaulting to the name `default`

### Loadbalancer

In v1.7.2+, there was the single `cf-load-balanced` VM extension for external
load balancing. In v2.x, this has been replaced with the following:

- cf-router-network-properties
- cf-tcp-router-network-properties
- diego-ssh-proxy-network-properties

Please be sure to update your cloud config accordingly.

## VM Sizing and Scaling

### VM Scaling Parameters

Defaults are as per `cf-deployment`

- `api_instances` - How many Cloud Controller API nodes to deploy

- `cc_worker_instances` - How many cc-worker nodes to deploy.

- `credhub_instances` - How many credhub nodes to deploy.

- `doppler_instances` - How many doppler nodes to deploy.

- `diego_api_instances` - How many Diego BBS nodes to deploy.
  (`bbs_instances` from v1.x will be translated to this value during
  deployment)

- `diego_cell_instances` - How many Diego Cells (runtimes) to deploy.
  (`cell_instances` from v1.x will be translated to this value during
  deployment)

- `haproxy_instances` - How many HAProxy instances to deploy. Defaults to
  `2`, only valid if `haproxy` feature enabled.

- `log_api_instances` - How many loggregator / traffic controller nodes to
  deploy. (`loggregator_instances` from v1.x will be translated to this
  value during deployment)

- `nats_instances` - How many NATS message bus nodes to deploy.

- `router_instances` - How many gorouter nodes to deploy.

- `scheduler_instances` - How many Diego auctioneers to deploy.
  (`diego_instances` from v1.x will be translated to this value during
  deployment)

- `tcp_router_instances` - How many TCP router nodes to deploy.

- `uaa_instances` - How many UAA nodes to deploy.

### VM Types

Upstream `cf-deployments` only supports three vm types: minimum, small and
small-highmem. To fine-tune these vms for each instance type, you can use the
following:

- `api_vm_type` - What type of VM to deploy for the nodes in
  the Cloud Controller API cluster. Defaults to `api`.
  Recommend `2 cpu / 4g mem`.

- `cc_worker_vm_type` - What type of VM to deploy for the cc-worker nodes.
  Recommend `1 cpu / 2g mem`.

- `credhub_vm_type` - What type of VM to deploy for the credhub nodes.
  Recommend `1 cpu / 2g mem`.

- `diego_api_vm_type` - What type of VM to deploy for the Diego BBS
  nodes. (`bbs_vm_type` from v1.x will be translated to this value during
  deployment)
  Recommend `1 cpu / 2g mem`.

- `diego_cell_vm_type` - What type of VM to deploy for the Diego Cells
  (application runtime). These are usually very large machines.
  (`cell_instances` from v1.x will be translated to this value during
  deployment)
  Recommend `4 cpu / 16g mem`.

- `doppler_vm_type` - What type of VM to deploy for the doppler nodes.
  Recommend `1 cpu / 2g mem`.

- `nats_vm_type` - What type of VM to deploy for the nodes in
  the NATS message bus cluster. Defaults to `nats`.
  Recommend `1 cpu / 2g mem`.

- `log_api_vm_type` - What type of VM to deploy for the
  loggregator traffic controller nodes. (`loggregator_vm_type` from v1.x
  will be translated to this value during deployment)
  Recommend `2 cpu / 4g mem`.

- `router_vm_type` - What type of VM to deploy for the gorouter
  nodes.
  Recommend `1 cpu / 2g mem`.

- `errand_vm_type` - What type of VM to deploy for the
  smoke-tests errand. Defaults to `errand`. Recommend `1 cpu / 2g mem`.

  Note: The known errands are `smoke-tests` and `rotate-cc-database-key`.
  If you need to change just one of these, you can use
  `<errand_type_with_underscores_replacing_dashes>_vm_type`

- `scheduler_vm_type` - What type of VM to deploy for the Diego
  orchestration nodes (not the cells, the auctioneers). (`diego_instances`
  from v1.x will be translated to this value during deployment)
  Recommend `2 cpu / 4g mem`.

- `tcp_router_vm_type` - What type of VM to deploy for the TCP router nodes.
  Recommend `1 cpu / 2g mem`.

- `uaa_vm_type` - What type of VM to deploy for the nodes in
  the UAA cluster.
  Recommend `2 cpu / 4g mem`.

*Note:* For known instance groups, the underscores are automatically converted
to hyphens to determine the matching `instance_group` for the specified
`*_vm_type` params. For user specified, you must specify the hyphen or
underscore as used in the `instance_group`.

Known instance groups are:
api, cc-worker, credhub, database, diego-api, diego-cell, doppler,
errand, haproxy, log-api, nats, rotate-cc-database-key, router, scheduler,
singleton-blobstore, smoke-tests, tcp-router, and uaa

## Branding Configuration

An operator may need to set the branding options available through a
typical UAA deployment. Genesis exposes these configuration options
via parameters. Use cases, and examples are below:

### Logos

- `cf_branding_product_logo`

The `cf_branding_product_logo` is base64 encoded image that's
displayed on pages such as `login.$system_domain`. Base64 is a
binary-to-text encoding scheme. This allows us to fit an image into
a YAML file. To convert your image into base64, use the following
command:

`cat logo.png | base64 | tr -d '\n' > logo.png.base64`

This shell command takes `logo.png` and converts it to base64,
and then strips the `\n` characters usually found in base64 output.
This content is then placed in `logo.png.base64`, whose contents
can be easily pasted into your Genesis environment file.

- `cf_branding_square_logo`

The `cf_branding_square_logo` is a smaller version of your
`cf_branding_product_logo`, used in the navigation header and other
places within the CF web UI. You can use the command listed directly
above to convert your image to base64.

### Footer Text & Legal

- `cf_footer_legal_text`
A string to display in the footer, typically used for compliance
text. This string is displayed on all UAA pages.

- `cf_footer_links`
A YAML list of links to display at the footer of all UAA pages.
Example:
```
params:
  cf_footer_links:
    Terms: /exampleTerms
    Privacy Agreement: privacy_example.html
    Plug: http://starkandwayne.com/
```

Where the resulting link will be the string "Terms" that directs to
`/exampleTerms`

## Cloud Configuration

Aside from the different VM and disk types described above, in the
_Sizing & Scaling Parameters_ section, your cloud config must
define the following VM extensions:

- `cf-elb` - Cloud-specific load balancing properties, for
  HTTP/HTTPS load balancing (i.e. via Amazon's ELBs).

- `ssh-elb` - Cloud-specific load balancing properties, for TCP
  load balancing of `cf ssh` connections.

### Azure Availability Sets

The Microsoft Azure Cloud does not implement availability zones in
the sense that BOSH tends to use them. Instead, it expects you to
assign each group of VMs that ought to be fault-tolerant to a
named *availability_set*.

If the kit detects that your BOSH director is using the Azure CPI,
it will automatically include some configuration to activate these
availability sets for things that need HA / fault-tolerance.

You must, in turn, define the following VM extensions in your
cloud config:

1. `haproxy_as` - HAProxy availability set.
2. `nats_as` - NATS Message Bus cluster availability set.
3. `uaa_as` - UAA nodes availability set.
4. `api_as` - Cloud Controller API nodes availability set.
5. `doppler_as` - Doppler node availability set.
6. `loggregator_tc_as` - Loggregator / Traffic Controller
    availability set.
7. `router_as` - Router / SSH Proxy availability set.
8. `bbs_as` - Diego BBS availability set.
9. `diego_as` - Diego auctioneer availability set.
10. `cell_as` - Diego Cell (runtime) availability set.

An example `vm_extension` might be:

```
---
vm_extensions:
  - name: uaa_as
    cloud_properties:
      availability_set: us-west-prod-uaa

    # etc.
```

## Available Addons

- `setup-cli` - Installs cf CLI plugins, like 'Targets', which
  helps to manage multiple Cloud Foundries from a single jumpbox.

- `login` - Log into the Cloud Foundry instance as the admin.

- `smoketest` - Runs smoke tests to verify CF operation.

- `stratos` - Deploys and manages the Stratos console. It takes the commands `info`, `deploy`, `upgrade`, and `open`. The `upgrade` command pushes a new Stratos build to the existing app and leaves its environment, service bindings, and routes alone, and it refuses to run when the app does not exist yet. It accepts `--file <path>` for a local Stratos zip, `--version <ver>` to pick a release, `--skip-cf-check`, and `--rolling`, which uses a rolling deployment strategy so that the console stays up during the upgrade.

## Runtime Configs

The kit builds one runtime config, `system_metrics`, which runs the `loggr-system-metrics-agent` on every other deployment of the director that deploys CF. We enable it under `bosh-configs.runtime`, and the post-deploy hook uploads it after each CF deploy:

```yaml
kit:
  features:
  - cf-deployment/operations/addons/add-system-metrics-agent

bosh-configs:
  runtime:
    system_metrics:
      params:
        excluded_deployments: [blacksmith]
```

The agents use the `system_metrics` certificate that the upstream `add-system-metrics-agent` ops file has the director generate in CredHub for the CF deployment, so the build is skipped until the environment lists that feature. The runtime config names the certificate by its CredHub path, and the director fills it in as it deploys each VM, so no certificate or key leaves CredHub. The CF deployment itself is always excluded, because the ops file already runs the agent there, and each name under `excluded_deployments` is prefixed with the environment name unless it already carries it.

## History

Version 2.5.x adds STACKIT support, changes default runtime stack to cflinuxfs4.

Version 2.0.0 refactored to be based on upstream `cf-deployment` de-facto
deployment repository (v12.45.0)

Version 1.7.0 primarily removes static IPs and consolidates the
`access` and `router` instance groups, without updating any
software or behavior.

Version 1.6.0 is based on changes up to v9.5.0 of the cf-deployment release

Version 1.5.0 completely removes usage of consul, instead relying on BOSH DNS.

Version 1.0.0 was the first version to support Genesis 2.6 hooks
for addon scripts and `genesis info`.

Up through version 0.3.1 of this kit, there was a subkit / feature
called `shield` which colocated the SHIELD agent for performing
local backups of the consul cluster. As of version 1.0.0, this
model is no longer supported; operators are encouraged to use BOSH
runtime configs to colocate addon jobs instead.
