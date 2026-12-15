<!--- Release Notes for v4.0.0 -- Do not move --->

# Cloud Foundry Genesis Kit v4.0.0

This is a major release. It moves the kit to cf-deployment 62, and several changes need an operator to act before the first deploy. We list those first, along with what to do about each one.

## Breaking changes

- **cf-deployment moves from 56 to 62.**

  The kit vendors cf-deployment v62.0.0, where v3.2.1 carried v56. Every release that cf-deployment pins has moved with it, and Diego, CAPI, UAA, routing, and the buildpacks all jump several versions. We read the manifest diff with `genesis manifest` before we deploy, and we plan for a full roll of the instance groups. Environments that pin a `cf-deployment-version-*` feature should either drop it or name v62.0.0 or later.

- **cflinuxfs5 becomes the default stack.**

  cflinuxfs5 is built on Ubuntu 24.04, and it is now the stack that a new app gets when we push without naming one. cflinuxfs4 stays installed beside it on every Diego cell and isolation segment cell. Cloud Controller records an app's stack when the app is created, so the apps we already run keep cflinuxfs4. A blue-green deploy pushes a new app under a fresh name, so the first one after the upgrade lands on cflinuxfs5. To keep cflinuxfs4 as the default, we add the `cflinuxfs4-default` feature to the environment before we upgrade. To move one existing app, we run `cf push APP -s cflinuxfs5`.

- **The `gcp-use-access-key` feature is removed.**

  cf-deployment dropped its access key operations file when the external blobstore moved off the fog library, and Google storage now takes only a service account JSON key. An environment that still lists `gcp-use-access-key` fails to render, and the error says why. We remove the feature, keep `gcp-blobstore`, and populate the `gcs_service_account_json_key` credential.

- **External blobstores move to storage-cli.**

  Every external blobstore feature now configures Cloud Controller for storage-cli, which replaces fog. This covers AWS S3, Google, Azure, Minio, STACKIT, and the PVE blobstore. Some parameters change as a result. The Minio and STACKIT S3 endpoints become hostnames without a protocol, named `blobstore_minio_host` and `blobstore_s3_host`, and storage-cli addresses S3 buckets in path style unless we set `blobstore_s3_host_style` to `true`. storage-cli accepts no CA parameter, so a private CA must reach the VMs through the os-conf `ca_certs` runtime config. The MANUAL lists every blobstore parameter, and we check each external blobstore environment against it before we deploy. The kit refuses to render an external blobstore against a cf-deployment tree that still wires fog.

- **A new secret is needed, so we run `genesis add-secrets` first.**

  cf-deployment 62 adds the `ssh_proxy_cc_tls` variable, which is a client certificate signed by the internal service CA for the SSH proxy. An environment that upgrades from 3.x does not have it in the secrets store, and `genesis check-secrets` reports it missing. We run `genesis <env> add-secrets` before the deploy, and it generates the one new certificate. The kit sets no value for it, so anything an operator wrote by hand into an environment file should be removed in favor of the generated secret.

## Genesis minimum

The kit needs Genesis 3.1.0 or later, the same minimum as v3.2.1.

## BOSH releases

These are the versions that cf-deployment v62.0.0 pins, plus the three the kit adds on top.

| Release | Version |
|---|---|
| binary-buildpack | 2.0.1 |
| bosh-dns-aliases | 0.0.5 |
| bpm | 1.4.44 |
| capi | 1.251.0 |
| cf-cli | 2.10.0 |
| cf-networking | 3.128.0 |
| cf-smoke-tests | 42.0.281 |
| cflinuxfs4 | 1.333.0 |
| cflinuxfs5 | 0.66.0 |
| credhub | 2.15.29 |
| diego | 2.152.0 |
| dotnet-core-buildpack | 2.4.54 |
| garden-runc | 1.105.0 |
| go-buildpack | 1.11.2 |
| java-buildpack | 5.1.1 |
| log-cache | 3.2.17 |
| loggregator | 107.0.38 |
| loggregator-agent | 8.3.31 |
| nats | 57.26.0 |
| nginx-buildpack | 1.2.41 |
| nodejs-buildpack | 1.9.7 |
| php-buildpack | 5.1.5 |
| pxc | 2.0.14 |
| python-buildpack | 1.9.9 |
| r-buildpack | 1.2.28 |
| routing | 0.397.0 |
| ruby-buildpack | 1.11.4 |
| silk | 3.128.0 |
| staticfile-buildpack | 1.6.41 |
| statsd-injector | 1.11.63 |
| uaa | 79.10.0 |
| haproxy (kit overlay) | 17.0.1+3.2.26 |
| bosh-disk-services (with `bosh-disk-volume-services`) | latest, or `bosh_disk_services_release_version` |
| garden-runc (only with `resolute`) | 1.105.0+fivetwenty.1 |

## Fixes and features since v3.2.1

- Cloud Foundry on PVE can now spread across several availability zones without starving compilation, and the PVE disk sizes were reworked to leave room for the root disk carve. Cloud Controller workers and the scheduler get a 16G root disk on PVE.

- The `router` instance group is now recognized for instance counts and VM types, so `router_instances` and the router VM type parameter work in every environment.

- Gorouter's backend trust list now includes the Blacksmith CA, so the routers can reach Blacksmith-brokered services that present certificates from it.

- OCFP cells now trust the self-signed HAProxy CA. This fixes the Stratos console's calls to UAA on environments that use the `self-signed` feature.

- The new `bosh-disk-volume-services` feature deploys the bosh-disk volume driver on every Diego cell, along with its broker and provisioner.

- The `use-jammy` feature from v3.2.1 is kept. It deploys the Jammy stemcell and fixes the silk-cni DNS address. It cannot be combined with `resolute`, `compiled-releases`, or `vendored-compiled-releases`, because the compiled releases are built for Noble, and the kit refuses each of those combinations. The compiled-release errors tell us to drop the compiled feature or add `source-releases`. The kit also refuses `use-jammy` on PVE, which is Noble only.

- The Stratos addon deploys Stratos 5.x, and the `upgrade` command from v3.2.1 is kept. The addon's `upgrade` command pushes a new build to the existing app and leaves its environment, service bindings, and routes alone. It takes `--file`, `--version`, and `--rolling`, and it refuses to run when the app does not exist yet. The service list lookup in `deploy` no longer hangs, because it reads the JSON in Perl.

- The Spring Cloud Services addon handles local file paths and the new Java buildpack's JRE version format, and it reports clearer errors when it cannot unpack a file.

- Classic environments pass the pre-deploy cloud-config check, and non-PVE OCFP environments no longer fail with a missing PVE network bridge.

- Development environments on AWS get an 8192 MB ephemeral disk in place of 4096 MB.

- The kit can deploy the `resolute` stemcell as an experimental opt-in feature.

- An environment that enables `bosh-configs.runtime.system_metrics` must now also list the `cf-deployment/operations/addons/add-system-metrics-agent` ops file, and we redeploy CF first so that the runtime config can use the certificate that the ops file generates.

- The classic `cflinuxfs4` feature is now a no-op that prints a warning, because the kit installs cflinuxfs4 by default.

- OCFP environments that use NFS with LDAP must add `nfs-ldap` or `nfs-ldap-tls` to their features, because LDAP is no longer turned on for every NFS environment.

## The resolute garden-runc pin

Under the `resolute` feature only, the kit replaces garden-runc with `1.105.0+fivetwenty.1`, a build of upstream 1.105.0 whose garden job ships a corrected AppArmor profile. Ubuntu 26.04 stacks a second label on container processes, and the stock profile then denies signals and `ps` between processes in the same container. We carry the patched build until the upstream fix, garden-runc-release pull request 421, lands in a release, and then we drop the pin. Environments that do not use `resolute` get the stock garden-runc 1.105.0.
