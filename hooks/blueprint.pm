package Genesis::Hook::Blueprint::CF v4.0.0;

use v5.20;
use warnings;

# Only needed for development
BEGIN {push @INC, $ENV{GENESIS_LIB} ? $ENV{GENESIS_LIB} : $ENV{HOME}.'/.genesis/lib'}
use parent qw(Genesis::Hook::Blueprint);

use Genesis qw/
	info warning error bail new_enough debug trace
	in_array uniq compare_arrays
	run curl sentence_join struct_lookup
	mkdir_or_fail mkfile_or_fail load_yaml load_yaml_file save_to_yaml_file slurp
/;
use Genesis::State qw/envset/;
use Archive::Tar;
use JSON::PP qw/decode_json encode_json/;
use IPv4;

sub init {
	my $class = shift;
	my $obj = $class->SUPER::init(@_);
	$obj->check_minimum_genesis_version('3.1.0');

	# FIXME: this should not be needed when we move to Genesis 3.2.x and branchified pipelines
	# Set up operations directory path
	# REFACTOR: this should be moved to a common method in Genesis::Hook::Blueprint, so all kits can be updated en masse
	$obj->{custom_ops_dir} = envset('PREVIOUS_ENV')
		? ".genesis/cached/$ENV{PREVIOUS_ENV}/ops"
		: "ops";

	$obj->{upstream_dir} = '.'; # user must specify the cf-deployment dir as part of the feature
	$obj->{upstream_pattern_match} = qr/^cf-deployment\/operations\/(.*)$/;

	return $obj;
}

sub perform {
	my $self = shift;

	# Store raw features
	$self->{raw_features} = [$self->features]; # Get raw features from env
	$self->{params} = $self->env->params->{params} // {}; # Get environment parameters

	# The HAProxy default is IaaS-aware: opt-out on aws/gcp/azure (platform LB
	# fronts the routers), default-on elsewhere. The features hook resolves
	# this for the persisted feature list, but blueprint reads the raw env
	# feature list via want_feature()/iteration, so resolve it here too.
	#   - explicit 'haproxy' keeps haproxy on any IaaS (no double-add)
	#   - opt out with 'no-haproxy' (alias 'external-lb'; deprecated 'omit-haproxy')
	#   - listing both is a hard error
	# When opted out, the haproxy ops file + TLS overlays and the haproxy
	# cloud-config allocation are skipped; routers are exposed for external LB.
	$self->_resolve_haproxy_default();

	# Override instance counts if small-footprint is requested
	if ($self->want_feature('small-footprint')) {
		for my $instance_group (keys $self->_is_instance_group->%*) {
			# These default to a single instance.
			next if in_array($instance_group, qw{errand smoke-tests database singleton-blobstore rotate-cc-database-key});
			# Don't add windows diego cells if not requested
			next if $instance_group eq 'windows2019-cell' && !$self->want_feature('windows-diego-cells');
			$self->{params}{"${instance_group}_instances"} //= 1;
		}
	}

	# Custom CF Versions
	$self->handle_custom_cf_versions();

	# Add base CF deployment files
	$self->add_files(
		"cf-deployment/cf-deployment.yml",
		"overlay/base.yml",
		"overlay/upstream_version.yml"
	);

	if ($self->want_feature("ocfp")) {
		$self->validate_ocfp_features(); #TODO: make this method
		return $self->process_ocfp_features();
	} else {
		$self->validate_classic_features(); #TODO: make this method
		return $self->process_classic_features();
	}

}

sub process_classic_features {
	my ($self) = @_;
	my $iaas       = $self->iaas; # Get IaaS from environment instead of feature.
	my $blobstore  = $self->requested_blobstore;
	my $env_params = $self->env->params; # Get environment parameters
	my $ops_dir    = $self->ops_dir;

	my @valid_databases = qw{
		+internal-db
		local-postgres-db local-mysql-db
		mysql-db postgres-db
	};
	my ($database, $local_db) = $self->requested_database;

	my $is_bare = $self->want_feature("bare");

	# Setup the base configuration
	if ($is_bare) {
		$self->add_files(
			# Minimal injections for Genesis compliance
			$self->want_feature("partitioned-network")
				? 'operations/rename-network-and-deployment.yml'
				: 'cf-deployment/operations/rename-network-and-deployment.yml'
		);

		my @invalid_bare_features = qw{}; # Not sure we need this...

		# REFACTOR: move this to validation?
		bail(
			"Cannot have #C{bare} feature when migrating from v1 or using external blobstores in v1 migration context."
		) if $self->want_feature('+migrated-v1-env')
			|| $blobstore ne '+internal-blobstore';

		my @invalid_requested_features = grep {
			$self->want_feature($_)
		} @invalid_bare_features;
		bail(
			"Cannot have #C{bare} feature with requested features: "
			. join(", ", @invalid_requested_features)
		) if @invalid_requested_features;

	} else {
		# REFACTOR: this is a common part, should be moved to a common method
		$self->add_files(qw{
			operations/rename-network-and-deployment.yml
			overlay/identity.yml
			overlay/override-app-domains.yml
			overlay/ten-year-ca-expiry.yml
			overlay/uaa-branding.yml
		});

		$self->add_files_if_wants('v1-vm-types' => 'overlay/addons/v1-vm-types.yml');

		# Handle custom AZs and singular AZ - REFACTOR: this is a common part
		$self->add_files(
			'cf-deployment/operations/scale-to-one-az.yml',
			'operations/scale-to-one-az.yml'
		) if $iaas eq 'azure' || $self->want_feature(
			qr{^(small-footprint|cf-deployment/operations/scale-to-one-az)$}
		);
		$self->add_files('operations/custom-azs.yml');

		# FIXME: This should appear near the end
		# REFACTOR: this is a common part, should be moved to a common method
		# Use whatever release overrides are specified in the kit.
		if ($self->want_feature('source-releases')) {
			$self->add_files('overlay/override-releases/source.yml');
		} else {
			$self->add_files('overlay/override-releases/compiled.yml');
		}
	}

	$self->add_files(
		'overlay/blobstore/meta.yml'
	) if $self->want_feature("+migrated-v1-env")
		|| $blobstore ne "+internal-blobstore";

	# Features already consumed above, so the positional dispatch below must
	# not see them again. 'bare' and 'partitioned-network' select the base
	# configuration at the top of this sub and contribute no further merge
	# file of their own; leaving them off this list drops them into the
	# dispatch chain, where they fall through to its "Unknown feature" bail.
	my @direct_features = qw{
		bare partitioned-network
		compiled-releases source-releases resolute
		small-footprint cf-deployment/operations/scale-to-one-az
		v1-vm-types v2-nats-credentials
		aws-blobstore-iam gcp-use-access-key
		blobstore-suffix no-blobstore-suffix
		cflinuxfs4
		tls self-signed
		isolation-segments
		nfs-ldap nfs-ldap-tls
		vip use-jammy
	};

	my ($remaining_features) = compare_arrays(
		[$self->features], \@direct_features
	);

	# Configure each positional feature
	for my $feature (@$remaining_features) {

		# Blobstores
		if ($feature eq "+internal-blobstore") {
			# Internal blobstore is the default, no need to add files
		} elsif ($feature eq $blobstore) {
			$self->enable_external_blobstore($blobstore);

		# Databases
		} elsif ($feature eq "+internal-db" || in_array($feature, @valid_databases)) {
			# We've already validated the database feature, so we can just add it.
			$self->enable_requested_database($database, $local_db);

		# Integrations
		}	elsif ($feature eq "app-autoscaler-integration" ) {
			$self->add_files("overlay/addons/autoscaler.yml");
			$self->_add_app_autoscaler_releases();

		}	elsif ($feature eq "app-scheduler-integration" ) {
			$self->add_files("overlay/addons/app-scheduler.yml");

		} elsif ($feature eq "scs-integration" ) {
			$self->add_files("overlay/addons/scs.yml");

		} elsif ($feature eq "prometheus-integration" ) {
			$self->add_files("overlay/addons/prometheus.yml");

		} elsif ($feature eq "stratos-integration" ) {
			$self->add_files("overlay/addons/stratos.yml");

		} elsif ($feature eq "uaa-admin-client") {
			$self->add_files("overlay/addons/uaa-admin-client.yml");

		# Migration
		} elsif ( $feature eq "+migrated-v1-env" ) {
			$self->add_files("overlay/addons/migration.yml");

		# Other features
		} elsif ($feature eq "nfs-volume-services") {
			$self->enable_nfs_volume_services();

		} elsif ($feature eq "bosh-disk-volume-services") {
			$self->enable_bosh_disk_volume_services();

		} elsif ($feature eq "juicefs-volume-services") {
			$self->add_files("overlay/addons/juicefs-volume-services.yml");

		} elsif ( $feature eq "smb-volume-services" ) {
			$self->add_files("cf-deployment/operations/enable-smb-volume-service.yml");
			$self->add_files("overlay/addons/smb-volume-service.yml") unless $is_bare;

		} elsif ( $feature eq "enable-service-discovery" ) {
			$self->add_files("overlay/enable-service-discovery.yml");

		} elsif ( $feature eq "windows-diego-cells" ) {
			# Same upstream ops files as the OCFP path; only the OCFP-specific
			# trusted-cert and IaaS overlays differ, and those do not apply here.
			$self->enable_windows_diego_cells(!$self->want_feature('source-releases'));

		# Custom ops files from environment
		} elsif (-f $self->env->path("$ops_dir/${feature}.yml")) {
			$self->add_files($self->env->path("$ops_dir/${feature}.yml"));

		} else {
			$self->_process_common_positional_features($feature);
		}
	}

	### Post positional features processing

	# Isolation Segments (formerly features_isos)
	if ( $self->want_feature("isolation-segments") ) {
		$self->add_files("operations/diego-cells-networking.yml");
		my @segment_files = $self->_dynamic_isolation_segments();
		$self->add_files(@segment_files) if @segment_files;
	}

	# Automatically include trusted cas if they exist
	$self->_add_trusted_certs();

	# Use compiled releases if requested
	$self->add_files_if_wants('compiled-releases',
		"cf-deployment/operations/use-compiled-releases.yml",
		"overlay/override-releases/compiled.yml"
	);

	if (! $is_bare) {

		# Migration from v1
		if ($self->want_feature('+migrated-v1-env') && !$self->want_feature('v2-nats-credentials')) {
			$self->add_files("overlay/addons/migration-v1-nats-credentials.yml");
		}


		if (! $self->env->lookup('params.skip_ssl_validation')) {
			$self->add_files("cf-deployment/operations/stop-skipping-tls-validation.yml"); # Added .yml
		}

		# IaaS peculiarities
		if ($self->{cpi_name} eq 'azure') {
			$self->add_files("cf-deployment/operations/azure.yml", "overlay/azure_availability_sets.yml");
		} elsif ($self->{cpi_name} eq 'warden') {
			$self->add_files("cf-deployment/operations/bosh-lite.yml");
		}

		# Dynamic instance counts and VM types
		my @vm_type_ops = $self->_dynamic_instance_vm_types();
		$self->add_files(@vm_type_ops) if @vm_type_ops;
		my @count_ops = $self->_dynamic_instance_counts();
		$self->add_files(@count_ops) if @count_ops;

		# VIP network support
		if ($self->want_feature('vip')) {
			my @vip_ops = $self->_dynamic_vip_network_support();
			bail(
				"VIP feature requested but no VIPs configured!"
			) unless @vip_ops;
			$self->add_files(@vip_ops);
		}
	}

	# Use Jammy stemcell instead of Noble (also fixes silk-cni DNS address)
	if ($self->want_feature('use-jammy')) {
		# The classic compiled releases are built for noble, and use-jammy
		# moves the stemcell to jammy, so the two can never match.
		bail(
			"Cannot use both the #c{use-jammy} and #c{compiled-releases} " .
			"features: the compiled releases are built for ubuntu-noble, " .
			"and #c{use-jammy} deploys the ubuntu-jammy stemcell.  Compiled blobs " .
			"only run on the stemcell lineage they were built against.  Remove " .
			"#c{compiled-releases}, or use #c{source-releases} so that the " .
			"director compiles the releases from source."
		) if $self->want_feature('compiled-releases');
		$self->add_files('cf-deployment/operations/use-jammy-stemcell.yml');
	}

	# Ubuntu resolute stemcells - last, so it wins over the stemcell default.
	$self->_enable_resolute();

	# Exodus migration fragments
	my $exodus_version = $self->env->exodus_lookup("kit_version", ""); # Use $self->env
	if ($exodus_version && !new_enough($exodus_version, "2.0.0-rc0")) {
		$self->add_files("operations/migrate/cells.yml");
		$self->add_files_if_wants("local-postgres-db",
			'operations/migrate/postgres.yml'
		);
	}

	$self->_add_juicefs_cell_group_files();

	return $self->done();
}

sub process_ocfp_features {
	my ($self) = @_;
	my $iaas      = $self->iaas; # Get IaaS from environment instead of feature.
	my $blobstore = $self->requested_blobstore;
	my $ops_dir   = $self->ops_dir;
	my $trusted_certs_usage = 0;

	my ($database, $local_db) = $self->requested_database;

	# Setup the base configuration that OCFP is placed on top of
	$self->add_files(qw{
		operations/rename-network-and-deployment.yml
		overlay/identity.yml
		overlay/override-app-domains.yml
		overlay/ten-year-ca-expiry.yml
		overlay/uaa-branding.yml
	});

	# Handle custom AZs and singular AZ - REFACTOR: this is a common part
	#   Ensure scale-to-one-az from cf-deployment is added if small-footprint is
	#   active The actual small-footprint feature handling will add its specific
	#   ops files.  This ensures the base cf-d scale-to-one-az is present if azure
	#   or explicitly requested.
	$self->add_files(
		'cf-deployment/operations/scale-to-one-az.yml',
		'operations/scale-to-one-az.yml'
	) if $self->iaas eq 'azure' || $self->want_feature(
		qr{^(small-footprint|cf-deployment/operations/scale-to-one-az)$}
	);
	$self->add_files('operations/custom-azs.yml');

	# Base OCFP configuration
	$self->add_files(qw(
		overlay/addons/autoscaler.yml
		overlay/addons/app-scheduler.yml
		overlay/addons/scs.yml
		overlay/addons/prometheus.yml
		overlay/addons/uaa-admin-client.yml
		overlay/blobstore/meta.yml
		overlay/enable-service-discovery.yml
		ocfp/meta.yml
		ocfp/ocfp.yml
	));

	if ($self->env->ocfp_config_lookup('net.topology', 'v2') eq 'v1') {
		# Wee need to use the greedy ocfp topology for v1
		$self->add_files('ocfp/v1-network.yml');
	}

	$self->_add_app_autoscaler_releases();

	# Add OCFP specific operations
	$self->add_files(
		"ocfp/${iaas}/ocf.yml",
		"ocfp/${iaas}/azs.yml",
		"ocfp/${iaas}/ssh-proxy.yml", # integrated support for ssh-proxy on routers - must come after ocf.yml
	);

	# Need to add compiled releases here, because external db selection
	# deletes a path for pxc and upstream will fail to find it.
	# Gate the vendored upstream file behind an explicit opt-in feature.
	# Since cf-deployment v60.5.0 the vendored use-compiled-releases.yml is
	# noble-compiled throughout, which matches the kit default stemcell, and
	# _validate_vendored_compiled_releases catches the case where an
	# environment pins a different lineage. When ocfp supplies its own
	# compiled-release pin (env-level ops layered after kit ops) this file
	# must not be included, or its URLs and sha1 values conflict. Omit it
	# unless the operator explicitly requests it via the
	# 'vendored-compiled-releases' feature.
	if (!$self->want_feature('source-releases') && $self->want_feature('vendored-compiled-releases')) {
		$self->_validate_vendored_compiled_releases();
		$self->add_files(
			"cf-deployment/operations/use-compiled-releases.yml",
		);
	}

	# PVE bloc invariant: ubuntu-noble only (the OCFP PVE CPI is built and
	# tested against noble; jammy is unsupported). The base overlay defaults
	# the stemcell to jammy, so force noble for PVE regardless of which
	# cf-deployment version is in play.
	if ($iaas eq 'pve') {
		$self->add_files("ocfp/pve/stemcell.yml");

		if (-f $self->kit->path("cf-deployment/operations/use-noble-stemcell.yml")) {
			# Pre-noble-default cf-deployment (e.g. 52.0.0): jammy is the default
			# and use-compiled-releases.yml is jammy-compiled, so it cannot pair
			# with the noble stemcell PVE requires. Swap to noble via the upstream
			# ops file and compile from source.
			if (!$self->want_feature('source-releases')) {
				$self->kit_bug(
					"On PVE this cf-deployment defaults to jammy; its jammy-compiled\n"
				  . "use-compiled-releases.yml is incompatible with the required\n"
				  . "noble stemcell. Add the 'source-releases' feature, or select a\n"
				  . "cf-deployment that defaults to noble (e.g. the\n"
				  . "'cf-deployment-version-56.5.0' feature) whose compiled releases\n"
				  . "are noble-built and work with 'compiled-releases'."
				);
			}
			$self->add_files(
				"cf-deployment/operations/use-noble-stemcell.yml",
			);
		}
		# else: cf-deployment defaults to noble (upstream removed
		# use-noble-stemcell.yml once noble became the default). Its compiled
		# releases are noble-compiled and bundle a cgroup-v2-clean bpm, so no
		# stemcell swap or source compile is needed -- 'compiled-releases' works
		# as-is on PVE.

		# Deploy-time wall-clock optimization ops for PVE. Order is load-bearing:
		# 1. ops-serialize-deploy: set /update/serial true as the baseline so
		#    stateful singletons (database, singleton-blobstore) remain sequential.
		# 2. no-canaries: zero the canary count to avoid the haproxy/bosh-dns
		#    deadlock on fresh deploys.
		# 3. ops-deserialize-igs: LAST — per-IG serial:false on the stateless route
		#    tier (router, tcp-router, diego-cell) so they roll in parallel. Must
		#    win over the deployment-level settings set by the files above.
		$self->add_files(
			"ocfp/pve/ops-serialize-deploy.yml",
			"ocfp/pve/no-canaries.yml",
			"ocfp/pve/ops-deserialize-igs.yml",
		);
	}

	# Blobstores
	if ($blobstore eq '+internal-blobstore') {
		$self->add_files('ocfp/internal-blobstore.yml');
	} else {
		$self->enable_external_blobstore($blobstore);
		$self->add_files('ocfp/external-blobstore.yml');
		$self->add_files_if_exists("ocfp/${iaas}/external-blobstore.yml");
	}

	# Databases
	$self->add_files("cf-deployment/operations/use-postgres.yml") if $database eq 'postgres';
	# FIXME: Postgres is the only supported local database for OCFP
	if ($local_db) {
		$self->add_files_if_exists(
			"ocfp/internal-db.yml",
			"ocfp/internal-${database}-db.yml", # Add specific database ops file
		);
	} else {
		$trusted_certs_usage++;
		$self->add_files_if_exists(
			"ocfp/external-db-prep.yml",
			"ocfp/external-db.yml",
			"ocfp/${iaas}/external-db.yml",
			"ocfp/external-${database}-db.yml", # Add specific database ops file
			"ocfp/${iaas}/external-{$database}-db.yml",
		);
	}

	# Process the remaining requested features in order
	my @handled_features = (
		'ocfp', 'self-signed', 'small-footprint',
		'source-releases', 'vendored-compiled-releases', 'use-jammy', 'isolation-segments',
		'resolute', 'cf-deployment/operations/scale-to-one-az',
		# The cloud-config hook reads 'partitioned-network' to lay out the
		# ocf-core/ocf-edge networks; it adds no merge file here, so name it
		# handled rather than letting the dispatch chain reject it.
		'partitioned-network',
		$blobstore, '+internal-db', 'local-postgres-db',
		'local-mysql-db', 'mysql-db', 'postgres-db',
		'nfs-ldap', 'nfs-ldap-tls', 'vip'
	);

	my ($remaining_features) = compare_arrays(
		[$self->features], \@handled_features
	);

	my @ops_files = ();
	for my $feature (@$remaining_features) {

		# Integrations - others are automatically included above
		if ($feature eq 'stratos-integration') {
			$self->add_files(
				'overlay/addons/stratos.yml',
				'ocfp/stratos.yml'
			);

		# Other OCFP features
		} elsif ($feature eq 'nfs-volume-services') {
			$self->enable_nfs_volume_services();
			$self->add_files('ocfp/nfs-broker.yml');

			# LDAP is opt-in, as it is outside OCFP: only nfs-ldap or
			# nfs-ldap-tls pulls the LDAP settings from the nfs/ldap secret.
			$self->add_files(
				'overlay/addons/nfs-ldap-config.yml',
				'ocfp/nfs-ldap.yml',
				'ocfp/nfs-ldap-data.yml'
			) if $self->_wants_nfs_ldap();

		} elsif ($feature eq 'bosh-disk-volume-services') {
			$self->enable_bosh_disk_volume_services();
			# Always: the base overlay leaves placement to the foundation, and
			# an OCFP foundation names its network, azs, vm types, and disk
			# types from generated metadata rather than from the cf-deployment
			# defaults of 'default', [z1], and 'minimal'.
			$self->add_files('ocfp/bosh-disk.yml');

		} elsif ($feature eq 'juicefs-volume-services') {
			# The driver joins the cells, which keep their OCFP placement, so
			# the base overlay is all an OCFP foundation needs.
			$self->add_files('overlay/addons/juicefs-volume-services.yml');

		} elsif ($feature eq 'smb-volume-services') {
			$self->add_files(
				'cf-deployment/operations/enable-smb-volume-service.yml',
				'overlay/addons/smb-volume-service.yml',
				'ocfp/smb-broker.yml'
			);

		} elsif ($feature eq 'windows-diego-cells') {
			$self->enable_windows_diego_cells(!$self->want_feature('source-releases'));
			$self->add_files(
				"ocfp/$iaas/windows.yml",
				"ocfp/trusted-certs-windows.yml"
			);
			$trusted_certs_usage++;

		# Custom ops files from environment
		} elsif (-f $self->env->path("$ops_dir/${feature}.yml")) {
			push @ops_files, $self->env->path("$ops_dir/${feature}.yml");

		} else {
			$self->_process_common_positional_features($feature, 'ocfp');
		}
	}

	### Post positional features processing

	# Add trusted certs if present
	my $env = $self->env;
	if ($env->vault->has($env->secrets_mount."/certs/org","ca")) {
		$self->add_files("ocfp/trust-org-ca.yml");
		$trusted_certs_usage++
	}
	if ($env->vault->has($env->exodus_mount.$env->name."/blacksmith","blacksmith_ca")) {
		$self->add_files("ocfp/trust-blacksmith-ca.yml");
		$trusted_certs_usage++
	}
	# The OCFP path always applies haproxy-tls, and only 'self-signed' keeps
	# haproxy-provided-cert from deleting haproxy_ca, so this is the case in
	# which the kit signs the HAProxy certificate itself.
	if ($self->want_feature('haproxy') && $self->want_feature('self-signed')) {
		$self->add_files("ocfp/trust-haproxy-ca.yml");
		$trusted_certs_usage++
	}
	# The trusted-certs ops files concatenate the trusted list into one
	# entry, so they load only while the list holds a certificate. An empty
	# list would give each trust store an empty entry.
	my ($env_replaces_trusted, $env_trusted) = $self->_env_trusted_certs;
	$trusted_certs_usage = 0 if $env_replaces_trusted;
	$trusted_certs_usage += $env_trusted;
	if ($trusted_certs_usage) {
		$self->add_files(
			"ocfp/trusted-certs.yml",
			"ocfp/trusted-certs-cflinuxfs4.yml",
			"ocfp/trusted-certs-cflinuxfs5.yml"
		);
		if ($self->want_feature('cflinuxfs3')) {
			$self->add_files("ocfp/trusted-certs-cflinuxfs3.yml");
		}
	}

	# Isolation Segments (formerly features_isos)
	if ( $self->want_feature("isolation-segments") ) {
		$self->add_files("operations/diego-cells-networking.yml");
		my @segment_files = $self->_dynamic_isolation_segments();    # Uses $self->{parsed_params}
		$self->add_files(@segment_files) if @segment_files;
	}

	# Dynamic instance counts and VM types
	my @vm_type_ops = $self->_dynamic_instance_vm_types();
	$self->add_files(@vm_type_ops) if @vm_type_ops;
	my @count_ops = $self->_dynamic_instance_counts();
	$self->add_files(@count_ops) if @count_ops;

	# VIP network support
	if ($self->want_feature('vip')) {
		my @vip_ops = $self->_dynamic_vip_network_support();
		bail(
			"VIP feature requested but no VIPs configured!"
		) unless @vip_ops;
		$self->add_files(@vip_ops);
	}

	if (! $self->env->lookup('params.skip_ssl_validation')) { # Should this always be on in OCFP?
		$self->add_files("cf-deployment/operations/stop-skipping-tls-validation.yml");
	}

	# IaaS peculiarities
	if ($iaas eq 'azure') {
		$self->add_files("cf-deployment/operations/azure.yml", "overlay/azure_availability_sets.yml");
	} elsif ($iaas eq 'warden') {
		$self->add_files("cf-deployment/operations/bosh-lite.yml");
	}

	# Use whatever release overrides are specified in the kit.
	if ($self->want_feature('source-releases')) {
		$self->add_files('overlay/override-releases/source.yml');
	} else {
		$self->add_files('overlay/override-releases/compiled.yml');
	}

	# Use Jammy stemcell instead of Noble (also fixes silk-cni DNS address)
	if ($self->want_feature('use-jammy')) {
		# PVE is tested against noble only, and the jammy ops file would
		# override the noble stemcell that the PVE block forces above.
		bail(
			"The #c{use-jammy} feature is not supported on PVE: the PVE " .
			"stemcell is ubuntu-noble only, and jammy is unsupported there.  " .
			"Remove #c{use-jammy} from the environment's features."
		) if $iaas eq 'pve';
		$self->add_files('cf-deployment/operations/use-jammy-stemcell.yml');
	}

	# Ubuntu resolute stemcells - after the PVE stemcell block above, which
	# forces noble, so that the opt-in wins.
	$self->_enable_resolute();

	# Add custom ops files collected for OCFP
	$self->add_files(@ops_files) if @ops_files;

	$self->_add_juicefs_cell_group_files();

	# Route non-CF service UIs (shield, grafana, doomsday, concourse, etc.)
	# through the CF haproxy via host-based ACLs. Generated last so it lands
	# after the haproxy/tls overlays above in the merge order -- see
	# _generate_service_routes_ops for why that ordering matters.
	my $service_routes_ops = $self->_generate_service_routes_ops();
	$self->add_files($service_routes_ops) if $service_routes_ops;

	return $self->done();
}

# Utility methods
sub _gopatch_replace {
	my ($self, $path, $value) = @_;
	return "  - type: replace\n    path: ${path}\n    value: ${value}\n";
}

sub _gopatch_remove {
	my ($self, $path) = @_;
	return "  - type: remove\n    path: ${path}\n";
}

# Ubuntu resolute stemcells (opt-in; the default stays ubuntu-noble).
#
# Almost no compiled releases exist for resolute, so a resolute environment
# compiles its releases from source on the director.  That rules out anything
# that pins noble-compiled tarballs.
sub _enable_resolute {
	my ($self) = @_;
	unless ($self->want_feature('resolute')) {
		# Without the feature, cf-deployment's addons would skip resolute VMs.
		bail(
			"The environment sets #c{params.stemcell_os} to ubuntu-resolute " .
			"without the #c{resolute} feature.  Enable the feature and remove " .
			"that parameter."
		) if $self->env->lookup('params.stemcell_os', 'ubuntu-noble') eq 'ubuntu-resolute';
		return;
	}

	bail(
		"Cannot use both the #c{resolute} and #c{use-jammy} features.  Each one " .
		"picks the stemcell os, and an environment deploys only one of " .
		"ubuntu-resolute and ubuntu-jammy.  Remove one of the two features."
	) if $self->want_feature('use-jammy');

	for my $feature (qw(compiled-releases vendored-compiled-releases)) {
		bail(
			"Cannot use both the #c{resolute} and #c{$feature} features: the " .
			"compiled releases are built for ubuntu-noble, and resolute " .
			"compiles its releases from source on the director."
		) if $self->want_feature($feature);
	}
	bail(
		"Cannot use both the #c{resolute} and #c{windows-diego-cells} features: " .
		"there is no resolute stemcell for the Windows cells."
	) if $self->want_feature('windows-diego-cells');

	# An environment value for params.stemcell_os would override the overlay.
	my $stemcell_os = $self->env->lookup('params.stemcell_os', 'ubuntu-resolute');
	bail(
		"The #c{resolute} feature sets the stemcell os to ubuntu-resolute, but " .
		"the environment sets #c{params.stemcell_os} to #R{$stemcell_os}.  " .
		"Remove that parameter."
	) if $stemcell_os ne 'ubuntu-resolute';

	$self->_refuse_unpatched_garden_runc();

	$self->add_files(
		'overlay/addons/resolute.yml',
		'overlay/addons/resolute-addons.yml',
		'overlay/addons/resolute-garden-runc.yml',
	);
}

# _refuse_unpatched_garden_runc - Bail when the cf-deployment tree pins a
# garden-runc version that overlay/addons/resolute-garden-runc.yml has no
# patched build of. The overlay replaces the whole release entry with a build
# of one upstream version, so against any other tree it would silently move
# garden-runc to a version that cf-deployment was never tested with. The tree
# is whichever one is on disk at render time (vendored, or swapped in by a
# cf-deployment-version-* feature), so read cf-deployment.yml rather than
# trust the kit's version.
sub _refuse_unpatched_garden_runc {
	my ($self) = @_;

	my $patched_version = '1.105.0';
	my $manifest_path = $self->kit->path("cf-deployment/cf-deployment.yml");
	my ($tree_version) = (-f $manifest_path ? slurp($manifest_path) : '')
		=~ /^- name: garden-runc\n(?:  .*\n)*?  version: ["']?([^"'\s]+)/m;
	return if ($tree_version // '') eq $patched_version;

	bail(
		"The #c{resolute} feature replaces garden-runc with a patched build of " .
		"v%s, but the cf-deployment tree in use pins garden-runc #R{%s}.  The " .
		"patched build would change the garden-runc version this cf-deployment " .
		"was tested with, so the kit needs a patched build of that version first.",
		$patched_version, $tree_version // 'nothing'
	);
}

# _validate_vendored_compiled_releases - Bail when the vendored
# use-compiled-releases.yml pins blobs compiled against a different stemcell
# lineage than the one this environment deploys. The ops file ships inside
# whichever cf-deployment tree is present at render time (bundled, or swapped
# in by a cf-deployment-version-* feature), so its lineage is only knowable by
# reading the file itself. A mismatch deploys fine and then fails at runtime
# against the wrong stemcell ABI, so catch it here instead.
sub _validate_vendored_compiled_releases {
	my ($self) = @_;

	# The vendored file is compiled for noble, and use-jammy moves the
	# stemcell to jammy, so the two can never match.
	bail(
		"Cannot use both the #c{use-jammy} and #c{vendored-compiled-releases} " .
		"features: the vendored compiled releases are built for ubuntu-noble, " .
		"and #c{use-jammy} deploys the ubuntu-jammy stemcell.  Compiled blobs " .
		"only run on the stemcell lineage they were built against.  Add the " .
		"#c{source-releases} feature so that the director compiles the releases " .
		"from source, or remove #c{use-jammy}."
	) if $self->want_feature('use-jammy');

	my $ops_path = $self->kit->path("cf-deployment/operations/use-compiled-releases.yml");
	return unless -f $ops_path;

	# Effective stemcell OS, mirroring overlay merge order: env params override
	# ocfp/pve/stemcell.yml (noble, PVE invariant), which overrides the
	# overlay/base.yml default. Both are noble now that upstream
	# cf-deployment defaults to noble, so the fallback is the same either way.
	my $stemcell_os = $self->env->lookup('params.stemcell_os', 'ubuntu-noble');

	my %lineages = map { ($_ => 1) } (slurp($ops_path) =~ /^\s*os:\s*["']?([\w.-]+)/mg);
	my @foreign = sort grep { $_ ne $stemcell_os } keys %lineages;
	return unless @foreign;

	bail(
		"The vendored #c{use-compiled-releases.yml} in the current cf-deployment ".
		"tree pins\nreleases compiled for #Y{%s}, but environment #C{%s} deploys ".
		"the #Y{%s}\nstemcell. Compiled blobs only run on the stemcell lineage ".
		"they were built\nagainst. Either select a cf-deployment whose compiled ".
		"releases match the\nstemcell (e.g. a #c{cf-deployment-version-*} feature ".
		"with %s-built blobs),\nor drop #c{vendored-compiled-releases} and compile ".
		"from source or supply an\nenv-level compiled-release pin.",
		join(', ', @foreign), $self->env->name, $stemcell_os, $stemcell_os
	);
}

# handle_custom_cf_versions - Handle custom cf-deployment versions if present
sub handle_custom_cf_versions {
	my ($self) = @_;

	# Check if we have one or more custom cf-deployment versions specified
	my ($custom_cf_version, @extra_cf_versions) = map {
		$_ =~ /^cf-deployment-version-(.*)$/ ? $1 : ()
	} @{$self->{raw_features}};

	# Only one custom cf-deployment version allowed
	bail(
		"Cannot specify more than one cf-deployment-version-* feature"
	) if scalar(@extra_cf_versions) > 0;
	return unless $custom_cf_version;

	warning(
		"#Y{Experimental Feature Enabled:} Custom cf-deployment version: $custom_cf_version"
	);

	# Fetch and cache the specified cf-deployment version
	my $custom_cf_file = "cf-deployment-${custom_cf_version}.tar.gz";
	my $addon_path = $self->env->path(".genesis/kits/addons/");
	mkdir_or_fail($addon_path) unless -d $addon_path;
	my $cfd_file = "$addon_path/$custom_cf_file";

	if (!-f $cfd_file) {
		my $source_url = "https://github.com/cloudfoundry/cf-deployment/archive/v${custom_cf_version}.tar.gz";
		info({stderr => 1},
			"  #i{Fetching custom cf-deployment version $custom_cf_version}",
			"  #i{from cloudfoundry/cf-deployment on github.com}");

		my ($out, $code, $err) = curl({file => $cfd_file}, $source_url);
		bail(
			"Failed to download cf-deployment v%s -- cannot continue!  Error:\n%s\n",
			$custom_cf_version, $err
		) if $code >= 300 && -f $cfd_file;

		# Validate the download
		my @tar_output = `tar -ztf "$cfd_file" | awk '{print \$NF}' | cut -d'/' -f1 | uniq`;
		my $topdir = $tar_output[0];
		chomp $topdir;

		bail("Downloaded cf-deployment v${custom_cf_version} doesn't look like a valid release -- cannot continue")
			unless $topdir eq "cf-deployment-${custom_cf_version}";
	} else {
		info({stderr => 1}, "  #i{Using cached copy of cf-deployment-${custom_cf_version} release}");
	}

  # Remove the existing cf-deployment directory
	my $cf_dir = $self->kit->path("cf-deployment");
	require File::Path;
	File::Path::remove_tree($cf_dir, {error => \my $err});
	bail("Failed to remove ./cf-deployment: " . join(", ", map { $_->{message} } @$err))
		if @$err;

	# Create a new cf-deployment directory
	mkdir_or_fail($cf_dir);

	# Extract the tar.gz file into the cf-deployment directory
	my $tar = Archive::Tar->new;
	$tar->read($cfd_file, 1); # 1 indicates gzip compression

	# Get all files and process them to remove the top-level directory
	my @files = $tar->get_files();
	for my $file (@files) {
		my $path = $file->full_path;
		# Remove the top-level directory (cf-deployment-v1.2.3/)
		$path =~ s|^[^/]+/||;
		next unless $path; # Skip if path becomes empty (was the top directory itself)

		my $dest_path = $self->kit->path("cf-deployment/$path");
		$file->extract($dest_path);
	}
	return 1;
}

# _juicefs_cell_group_files - The driver job for each extra cell group
# params.juicefs_cell_instance_groups names the cell groups beyond diego-cell
# that an environment adds itself, and each one takes the same driver job as
# diego-cell, because an app placed on a cell without the driver cannot mount
# its volume.  The result is one rendered ops file per group.
# The per-group driver files copy the driver job out of a group that has to
# exist already, and an environment ops file or an isolation segment can be
# what creates it.  Both paths therefore add them after every other file.
sub _add_juicefs_cell_group_files {
	my ($self) = @_;
	return unless $self->want_feature('juicefs-volume-services');
	$self->add_files($self->_juicefs_cell_group_files());
}

sub _juicefs_cell_group_files {
	my ($self) = @_;
	my $groups = $self->{params}{juicefs_cell_instance_groups} // [];
	$groups = [$groups] if defined($groups) && !ref($groups);

	my $srcdir = 'overlay/dynamic-templates';
	my $dstdir = 'overlay/dynamic';
	my $tmpl   = slurp($self->kit->path("$srcdir/cell-group-juicefs.yml"));

	my @files;
	foreach my $group (@$groups) {
		bail(
			"params.juicefs_cell_instance_groups holds #C{%s}, which is not a valid ".
			"instance group name other than diego-cell",
			$group // ''
		) if ref($group) || !defined($group) || $group !~ /^[a-z0-9][a-z0-9_-]*$/ || $group eq 'diego-cell';
		my $dst = "$dstdir/cell-group-$group-juicefs.yml";
		my $kit_dynamic_dir = $self->kit->path($dstdir);
		mkdir_or_fail($kit_dynamic_dir) unless -d $kit_dynamic_dir;
		mkfile_or_fail(
			$self->kit->path($dst),
			$tmpl =~ s/\{\{group-name\}\}/$group/gr
		);
		push @files, $dst;
	}
	return @files;
}

sub _dynamic_isolation_template_render {
	my ($self, $tmpl, $name) = @_;
	my $srcdir = 'overlay/dynamic-templates';
	my $dstdir = 'overlay/dynamic';
	my $src = "$srcdir/isolation-segment-${tmpl}.yml";
	my $dst = "$dstdir/isolation-segment-${name}-${tmpl}.yml";

  # Ensure the destination directory exists with full kit path
  my $kit_dynamic_dir = $self->kit->path($dstdir);
  mkdir_or_fail($kit_dynamic_dir) unless -d $kit_dynamic_dir;

	mkfile_or_fail(
		$self->kit->path($dst), slurp(
			$self->kit->path($src)
		) =~ s/\{\{segment-name\}\}/$name/mgr
	);
	return $dst;
}

sub _dynamic_isolation_segments {
	my ($self) = @_;
	my $env = $self->env;
	my @isolation_files = ();
	my $params_ref = $self->{params}; # Get environment parameters

	info("Processing isolation segments...") if $ENV{GENESIS_DEBUG};

	my @isolation_groups = ();
	if (exists $params_ref->{isolation_segments} && ref($params_ref->{isolation_segments}) eq 'ARRAY') {
		foreach my $segment (@{$params_ref->{isolation_segments}}) {
			if (exists $segment->{name}) {
				push @isolation_groups, $segment->{name};
				info("  Found isolation segment: %s", $segment->{name}) if $ENV{GENESIS_DEBUG};
			}
		}
	} else {
		info("  No isolation segments found in params") if $ENV{GENESIS_DEBUG};
		return ();
	}

	return () unless @isolation_groups;

	my @iso_seg_merges = ();
	push @iso_seg_merges, "overlay/dynamic-templates/isolation-segment-network.yml"
		if (!($self->want_feature("bare")) || $self->want_feature("partitioned-network"));

	push @iso_seg_merges, "overlay/dynamic-templates/isolation-segment-cflinuxfs3.yml"
		if ($self->want_feature("cflinuxfs3"));

	if ($self->want_feature("nfs-volume-services")) {
		push @iso_seg_merges, "overlay/dynamic-templates/isolation-segment-nfs.yml";
		if ($self->_wants_nfs_ldap()) {
			push @iso_seg_merges, "overlay/dynamic-templates/isolation-segment-nfs-ldap.yml";
			# OCFP sets each segment's LDAP CA from Vault through the
			# nfs-ldap-config fragment rendered below, so the TLS CA
			# override applies outside OCFP only.
			push @iso_seg_merges, "overlay/dynamic-templates/isolation-segment-nfs-ldap-tls.yml"
				if ($self->want_feature("nfs-ldap-tls") && !$self->want_feature("ocfp"));
		}
	}

	push @iso_seg_merges, "overlay/dynamic-templates/isolation-segment-smb.yml"
		if ($self->want_feature("smb-volume-services"));

	push @iso_seg_merges, "overlay/dynamic-templates/isolation-segment-juicefs.yml"
		if ($self->want_feature("juicefs-volume-services"));

	push @iso_seg_merges, "ocfp/meta.yml"
		if ($self->want_feature("ocfp"));

	# Supply the empty meta.ocfp.certs.trusted the per-segment
	# additional-trusted-certs fragment defers a grab against. See the
	# comment in that overlay for why the fragment cannot default it itself.
	push @isolation_files, "overlay/isolation-segments-trusted-certs.yml";

	foreach my $group (@isolation_groups) {
		info("  Processing isolation segment: %s", $group) if $ENV{GENESIS_DEBUG};

		my @additional_trusted_certs_files = ();
    my $isolation_segments = $params_ref->{isolation_segments};
    my $has_additional_trusted_certs = 0;

    foreach my $segment (@$isolation_segments) {
      if ($segment->{name} eq $group) {
        $has_additional_trusted_certs = scalar(@{$segment->{additional_trusted_certs} // []}) > 0;
        last;
      }
    }

		if ($self->want_feature("ocfp") || $has_additional_trusted_certs) {
			push @additional_trusted_certs_files, $self->_dynamic_isolation_template_render("additional-trusted-certs", $group);
			if ($self->want_feature("cflinuxfs3")) {
				push @additional_trusted_certs_files, $self->_dynamic_isolation_template_render("additional-trusted-certs-cflinuxfs3", $group);
			}
		}

		# Handle VM type override for isolation segment diego-cell instances
		my $diego_cell_vm_type_name = "diego-cell-$group";
		if ($self->env->lookup("bosh-configs.cloud.vm_types.$diego_cell_vm_type_name")) {
			my $vm_type_actual = $self->want_feature('ocfp')
				? $self->env->name . '.' . $self->env->type . '.vm-diego-cell-' . $group
				: $diego_cell_vm_type_name;

			my $vm_override_content = <<"EOF";
---
meta:
  vm_type: $vm_type_actual
EOF

			my $dstdir = 'overlay/dynamic';
			my $vm_override_file = "$dstdir/isolation-segment-$group-vm-type-override.yml";
			my $kit_dynamic_dir = $self->kit->path($dstdir);
			mkdir_or_fail($kit_dynamic_dir) unless -d $kit_dynamic_dir;
			mkfile_or_fail($self->kit->path($vm_override_file), 0644, $vm_override_content);
			push @iso_seg_merges, $vm_override_file;
		}

		my $dynamic_segment_fragment_file = "overlay/dynamic/isolation-segments-$group.yml";
		my $dynamic_segment_fragment_path = $self->kit->path($dynamic_segment_fragment_file);
		unshift @iso_seg_merges, "overlay/dynamic-templates/isolation-segment.yml";
		my @spruce_cmd = (
			'spruce', 'merge', '-m', '--prune', 'meta',
			(map {$self->kit->path($_)} @iso_seg_merges)
		);

		push @spruce_cmd, (map { $self->kit->path($_) } @additional_trusted_certs_files);

		# Add the user-provided isolation segment data
		my $segment_data = {meta => scalar struct_lookup($params_ref, "isolation_segments.${group}", {})};
		my $segment_json = encode_json($segment_data) =~ s/\(\( /(( defer /gr;
		my $fin_data = {
			"instance_groups" => [
				"(( prepend ))",
				"(( defer append ))"
			],
			genesis => {
				"env" => $env->name,
				"type" => $env->type,
				"secrets_mount" => $env->secrets_mount,
				"secrets_slug" => $env->secrets_slug,
				"secrets_base" => $env->secrets_base,
				"exodus_mount" => $env->exodus_mount,
				"exodus_slug" => $env->exodus_slug,
				"exodus_base" => $env->exodus_base,
				"ci_mount" => $env->ci_mount,
				"bosh_env" => scalar $env->bosh_env,
			}
		};
		if ($self->want_feature("ocfp")) {
			$fin_data->{genesis}{is_ocfp} = 1;
			$fin_data->{genesis}{ocfp_env} = $env->ocfp_env;
			$fin_data->{genesis}{ocfp_type} = $env->ocfp_type;
			$fin_data->{genesis}{ocfp_config_mount} = $env->ocfp_config_mount;
			$fin_data->{genesis}{ocfp_config_base} = $env->ocfp_config_base;
		};
		my $fin_json = encode_json($fin_data);

		my $segment_json_file = $self->env->workpath("segment_$group.json");
		my $append_json_file = $self->env->workpath("fin_$group.json");

		push @spruce_cmd,
			mkfile_or_fail($segment_json_file, $segment_json),
			mkfile_or_fail($append_json_file, $fin_json);

		my ($out, $rc, $err) = run(@spruce_cmd);
		bail(
			"Failed to generate isolation segment file for %s:\n%s",
			$group, $err||$out
		) if $rc;
		mkfile_or_fail( $dynamic_segment_fragment_path, 0644, $out);

		push @isolation_files, $dynamic_segment_fragment_file;
		push @isolation_files, $self->_dynamic_isolation_template_render("dns-sd", $group);
		push @isolation_files, $self->_dynamic_isolation_template_render("nfs-ldap-config", $group)
			if ($self->want_feature("nfs-volume-services") && $self->want_feature("ocfp") && $self->_wants_nfs_ldap());
	}
	return @isolation_files;
}

sub _dynamic_instance_vm_types {

	# FIXME: These use the old vm_types, not the generated ones by the cloud-cloud hook.
	# They should be predictable, but if we want different segments to have different vm types,
	# we need to handle that here and in the cloud-cloud hook.
	my ($self) = @_;
	my $params_ref = $self->{params}; # Get environment parameters
	my @instance_types_ops = ();
	my @used_groups_for_vm_types = (); # To track for duplicates
	my $types_op_file_content = "--- # Dynamically created instance type overrides\n";
	my $found_vm_types = 0;

	my $trans_map = _instance_group_translations();

	my @warnings = ();
	foreach my $key (keys %$params_ref) {
		if ($key =~ /^(.*)_vm_type$/) {
			$found_vm_types = 1;
			my ($inst_grp_orig, $type) = ($1, $params_ref->{$key});
			my $inst_grp = $inst_grp_orig;

			# Handle translations
			if (exists $trans_map->{$inst_grp}) {
				push @warnings, "Translated: params.$inst_grp_orig => params.$trans_map->{$inst_grp}";
				$inst_grp = $trans_map->{$inst_grp};
			}

			next if ($inst_grp eq 'errand' || $inst_grp eq 'haproxy'); # dealt with elsewhere

			my $dashed_inst_grp = $inst_grp;
			$dashed_inst_grp =~ s/_/-/g;
			push @warnings, "Unknown instance group $dashed_inst_grp (from $inst_grp_orig) - this may be bug in your environment files."
				unless exists _is_instance_group()->{$dashed_inst_grp};

			if ($self->want_feature('ocfp')) {
				# OCFP uses a different naming convention for vms
				# FIXME: Need to support different vm types for different segments
				$type = $self->env->name . '.' . $self->env->type . '.vm-' . $dashed_inst_grp;
			}
			$types_op_file_content .= $self->_gopatch_replace("/instance_groups/name=$dashed_inst_grp/vm_type", $type);
			push @used_groups_for_vm_types, $dashed_inst_grp;
		}
	}

	# Handle warning messages
	warning(
		"Found the following warnings while processing instance vm types:\n%s",
		join("\n", map {"[[  - >>$_\n"} @warnings)
	) if @warnings;

	my $errand_vm_type = $params_ref->{errand_vm_type} || "";
	if ($errand_vm_type) {
		$found_vm_types = 1;
		foreach my $errand_name (qw(smoke-tests rotate-cc-database-key)) {
			if (! in_array($errand_name, @used_groups_for_vm_types)) {
				$types_op_file_content .= $self->_gopatch_replace("/instance_groups/name=$errand_name/vm_type", $errand_vm_type);
				push @used_groups_for_vm_types, $errand_name;
			}
		}
	}

	if ($found_vm_types) {
		my @uniq_groups = uniq(@used_groups_for_vm_types);
		my ($dups) = compare_arrays(\@used_groups_for_vm_types, \@uniq_groups);
		bail(
			"Instance vm types specified (or translated as) multiple times: " . join(", ", @$dups)
		) if scalar(@$dups) > 0;

		my $types_op_file_path = "operations/dynamic/instance_types.yml";
		mkfile_or_fail($self->kit->path($types_op_file_path), 0644, $types_op_file_content);
		push @instance_types_ops, $types_op_file_path;
	}
	return @instance_types_ops;
}

sub _instance_count_overrides {
	my ($self) = @_;
	# This is a helper method to get the instance counts overrides from the environment parameters.
	return $self->{_memoized_instance_counts} if exists $self->{_memoized_instance_counts};

	my $params_ref = $self->{params}; # Get environment parameters
	my $trans_map = _instance_group_translations();
	my $counts = {};
	my @warnings = ();
	my @used_groups_for_counts = (); # To track for duplicates
	foreach my $key (grep {/^(.*)_instances$/} keys %$params_ref) {
		my ($inst_grp_orig, $count) = ($key =~ s/^(.*)_instances$/$1/r, $params_ref->{$key});
		my $inst_grp = $inst_grp_orig;

		# Handle translations
		next if ($inst_grp eq 'errand' || $inst_grp eq 'haproxy'); # dealt with elsewhere

		# The count ops merge after overlay/addons/no-tcp-routers.yml has deleted
		# the instance group, and a count for a group that is not there merges it
		# straight back in. small-footprint sets a default count for every group,
		# so this fires without the operator asking for it.
		next if ($inst_grp eq 'tcp-router' && $self->want_feature('no-tcp-routers'));

		if (exists $trans_map->{$inst_grp}) {
			push @warnings, "Translated: params.$inst_grp_orig => params.$trans_map->{$inst_grp}";
			$inst_grp = $trans_map->{$inst_grp};
		}

		my $dashed_inst_grp = $inst_grp;
		$dashed_inst_grp =~ s/_/-/g;
		push @warnings, "Unknown instance group $dashed_inst_grp (from $inst_grp_orig) - this may be bug in your environment files."
			unless exists _is_instance_group()->{$dashed_inst_grp};

		$counts->{$dashed_inst_grp} = $count;
		push @used_groups_for_counts, $dashed_inst_grp;
	}

	my $errand_instances = $params_ref->{errand_instances};
	if (defined $errand_instances) { # 0 is a valid value
		my @unconfigured_errands = grep { !exists $counts->{$_} } qw(smoke-tests rotate-cc-database-key);
		$counts->{$_} = $errand_instances for @unconfigured_errands;
	}

	# Check for duplicate instance group counts
	if (@used_groups_for_counts) {
		my @uniq_groups = uniq(@used_groups_for_counts);
		my ($dups) = compare_arrays(\@used_groups_for_counts, \@uniq_groups);
		bail(
			"Instance counts specified (or translated as) multiple times: " . join(", ", @$dups)
		) if scalar(@$dups) > 0;
	}

	# Handle warning messages
	warning(
		"Found the following warnings while processing instance vm types:\n%s",
		join("\n", map {"[[  - >>$_\n"} @warnings)
	) if @warnings;
	return $self->{_memoized_instance_counts} = $counts;
}


sub _dynamic_instance_counts {
	my ($self) = @_;
	my @instance_counts_ops = ();

	my $counts_opsfile_content = "--- # Dynamically created instance counts\n";
	my $count_overrides = $self->_instance_count_overrides();

	for my $dashed_inst_grp (keys %$count_overrides) {
		my $count = $count_overrides->{$dashed_inst_grp};
		$counts_opsfile_content .= $self->_gopatch_replace("/instance_groups/name=$dashed_inst_grp?/instances", $count);
	}

	if (keys %$count_overrides) {
		my $counts_opsfile_path = "operations/dynamic/instance_counts.yml";
		mkfile_or_fail($self->kit->path($counts_opsfile_path), 0644, $counts_opsfile_content);
		push @instance_counts_ops, $counts_opsfile_path;
	}

	return @instance_counts_ops;
}

sub _dynamic_vip_network_support {
	my ($self) = @_;
	debug("Processing VIP network support...");

	my $env = $self->env;
	my $param_vips = $env->lookup('params.vip') || {};
	my $vault_vips = $env->ocfp_config_lookup("public-ips") || {};
	my $vault_path = $env->ocfp_config_base . "public-ips";
	my @vip_ops = ();

	my @supported_types = ('router');
	push @supported_types, 'tcp-router' unless $self->want_feature('no-tcp-routers');
	push @supported_types, 'scheduler' unless $self->want_feature('ssh-proxy-on-routers') || $self->want_feature('ocfp');

	# Check for invalid VIP types
	my $msg = '';
	my @invalid_param_vips = grep {!in_array($_, @supported_types)} keys %$param_vips;
	$msg .= sprintf(
		"Invalid VIP types specified in params.vip: %s\n\n",
		join(", ", @invalid_param_vips)
	) if @invalid_param_vips;

	if ($self->want_feature('ocfp')) {
		# Need to remap vault keys to supported types due to historical reasons
		my %remap = (
			'cf_router' => 'router',
			'cf_tcp_router' => 'tcp-router',
			'cf_scheduler' => 'scheduler',
		);
		for my $key (keys %remap) {
			my $i = 0;
			my $idx_key;
			my @ips = ();
			while (exists $vault_vips->{$idx_key = "${key}_".$i++}) {
				push @ips, delete($vault_vips->{$idx_key});
			}
			$vault_vips->{$remap{$key}} = join(',', @ips) if @ips;
		}
		my @invalid_vault_vips = grep {!in_array($_, @supported_types)} keys %$vault_vips;
		$msg .= sprintf(
			"Invalid VIP types specified in vault: %s\n\n",
			join(", ", @invalid_vault_vips)
		) if @invalid_vault_vips;
	}

	warning(
		"${msg}Supported VIP targets are: %s\n\nThe invalid VIP types will be ignored.",
		join(", ", @supported_types)
	) if $msg;

	foreach my $type (@supported_types) {
		my $public_ips = undef;
		my $source = "";

		if ($self->want_feature("ocfp")) {
			if (exists $vault_vips->{$type}) {
				debug("Found VIP config for $type in vault");
				$public_ips = $vault_vips->{$type};
				$source = $env->vault->has("$vault_path:$type") ? "$vault_path:$type" : "$vault_path:cf_" . ($type =~ s/-/_/gr) . "_[0..n]";
			}
		}

		# Check for params override
		if ($param_vips->{$type}) {
			debug("%s", $self->want_feature('ocfp') && $public_ips
				? "OCFP mode: VIP config for $type overridden by params"
				: "Found VIP config for $type in params"
			);
			$public_ips = $param_vips->{$type};
			$source = "params.vip.$type";
		}

		if ($public_ips) {
			# 		Generate the dynamic overlay fragment
			my $vip_file = $self->_generate_vip_overlay($type, $public_ips, $source);
			push @vip_ops, $vip_file if $vip_file; # Only add if a file was generated

			debug("Generated VIP support for $type: $vip_file");
		}
	}
	return @vip_ops;
}

sub _generate_vip_overlay {
	my ($self, $type, $public_ips, $source) = @_;

	my $instance_count = $self->get_instance_count_for($type);
	return undef unless $instance_count;

	my $available_ips = IPv4->new($public_ips);
	if ($available_ips < $instance_count) {
		bail("Not enough VIPs available for %s (need %d, have %d) from %s -- cannot continue",
			$type, $instance_count, $available_ips->size, $source
		);
	}
	$available_ips = $available_ips->slice($instance_count);

	my $dstdir = 'overlay/dynamic';
	my $vip_file = "$dstdir/vip-for-${type}.yml";
	my $kit_dynamic_dir = $self->kit->path($dstdir);
	mkdir_or_fail($kit_dynamic_dir) unless -d $kit_dynamic_dir;

	my $basename = join('.', $self->env->name, $self->env->type); # FIXME: extract from CloudConfig, move to Hooks

	# Generate YAML content for VIP support
	my $content = <<"YAML";
---
instance_groups:
- name: $type
  networks:
  - default: [gateway, dns]
  - (( append ))
  - name: $basename.net-vip
    static_ips:
YAML
	$content .= sprintf("    - %s\n", $_) for $available_ips->spans;

	mkfile_or_fail($self->kit->path($vip_file), 0644, $content);
	return $vip_file;
}

# _generate_service_routes_ops - render params.ocfp_haproxy_service_routes
# into an ops file: haproxy frontend ACLs + use_backend lines, one raw_blocks
# backend per route, and a cert SAN per hostname. Returns the kit-relative
# file path, or undef when no routes are configured.
#
# Must be called after the 'haproxy' feature's ops files (overlay/routing/
# haproxy.yml and haproxy-tls.yml) have already been added via add_files --
# the generated ops target the haproxy job's properties and the haproxy_ssl
# cert's SAN list, both of which are created by those overlays. Placed after
# them in the merge order (spruce --go-patch applies ops in file order) so
# the paths already exist when these ops run.
sub _generate_service_routes_ops {
	my ($self) = @_;

	my $routes = $self->env->lookup('params.ocfp_haproxy_service_routes', []);
	bail(
		"params.ocfp_haproxy_service_routes must be an array of route hashes, got %s",
		ref($routes) || (defined($routes) ? "'$routes'" : '<undef>')
	) unless ref($routes) eq 'ARRAY';
	return undef unless @$routes;

	bail(
		"params.ocfp_haproxy_service_routes is configured but the 'haproxy' ".
		"feature is not active -- there is no CF haproxy to route through."
	) unless $self->want_feature('haproxy');

	# Routing and certificate naming are two separate jobs here, and only the
	# second one depends on who issued the certificate. On the provided-cert
	# path (TLS/OCFP active, 'self-signed' not requested), overlay/routing/
	# haproxy-provided-cert.yml deletes the haproxy_ssl variable, so there is
	# no SAN list for this kit to append to. The frontend and backend ops are
	# unaffected and still need to be emitted, because without them haproxy
	# has nothing routing these hostnames at all. So we skip only the SAN ops
	# and warn with the hostnames, which is what an operator needs in order to
	# check their own certificate covers them -- a wildcard usually does.
	my $manage_sans = $self->want_feature('self-signed');

	my $dstdir = 'overlay/dynamic';
	my $file   = "$dstdir/ocfp-haproxy-service-routes.yml";
	my $kit_dynamic_dir = $self->kit->path($dstdir);
	mkdir_or_fail($kit_dynamic_dir) unless -d $kit_dynamic_dir;

	# Conservative DNS-name validation -- these values are interpolated
	# straight into hand-built YAML (haproxy config lines, ops paths, and a
	# cert SAN), so anything that isn't a plain label/hostname (colons,
	# spaces, YAML metacharacters like a trailing ": ") must be rejected
	# loudly here rather than silently corrupting the generated ops file or
	# smuggling itself into a cert SAN.
	my $hostname_re = qr/^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$/;
	# Backend may be a bare hostname or an IP -- same character class, but a
	# single label is fine (no forced trailing domain).
	my $backend_re = qr/^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*$/;

	my (@frontend, @backends, @sans);
	my $i = 0;
	for my $r (@$routes) {
		bail("params.ocfp_haproxy_service_routes[%d] requires hostname and backend", $i)
			unless ref($r) eq 'HASH' && $r->{hostname} && $r->{backend};

		bail(
			"params.ocfp_haproxy_service_routes[%d].hostname '%s' is not a valid DNS hostname",
			$i, $r->{hostname}
		) unless $r->{hostname} =~ $hostname_re;

		bail(
			"params.ocfp_haproxy_service_routes[%d].backend '%s' is not a valid hostname or IP",
			$i, $r->{backend}
		) unless $r->{backend} =~ $backend_re;

		my $port = $r->{port} // 443;
		bail(
			"params.ocfp_haproxy_service_routes[%d].port '%s' is invalid -- must ".
			"be an integer between 1 and 65535",
			$i, $port
		) unless $port =~ /^[0-9]+$/ && $port >= 1 && $port <= 65535;
		my $ssl  = $r->{ssl}  // 'noverify';
		bail(
			"params.ocfp_haproxy_service_routes[%d].ssl '%s' is invalid -- must be ".
			"'noverify' or 'none' ('verify' is not yet supported, see MANUAL.md)",
			$i, $ssl
		) unless $ssl eq 'noverify' || $ssl eq 'none';
		my $name = "ocfp_route_$i";

		push @frontend, "acl host_$name req.hdr(host),host_only -i $r->{hostname}";
		push @frontend, "use_backend $name if host_$name";

		my $server = "server svc $r->{backend}:$port";
		$server .= " ssl verify none" if $ssl eq 'noverify';
		push @backends, [$name, "mode http\n$server\n"];

		push @sans, $r->{hostname};
		$i++;
	}

	my $content = "---\n";
	$content .= "- type: replace\n";
	$content .= "  path: /instance_groups/name=haproxy/jobs/name=haproxy/properties/ha_proxy/frontend_config?\n";
	$content .= "  value:\n";
	$content .= "  - $_\n" for @frontend;

	for my $b (@backends) {
		my ($name, $block) = @$b;
		$content .= "- type: replace\n";
		$content .= "  path: /instance_groups/name=haproxy/jobs/name=haproxy/properties/ha_proxy/raw_blocks?/backend/$name\n";
		$content .= "  value: |\n";
		$content .= "    $_\n" for split /\n/, $block;
	}

	if ($manage_sans) {
		for my $san (@sans) {
			$content .= "- type: replace\n";
			$content .= "  path: /variables/name=haproxy_ssl/options/alternative_names/-\n";
			$content .= "  value: $san\n";
		}
	} elsif (@sans) {
		warning(
			"#Y{params.ocfp_haproxy_service_routes} is routing %d hostname%s through ".
			"haproxy, but this environment brings its own certificate, so the kit ".
			"cannot add them as SANs. Make sure the certificate you provide covers ".
			"%s -- a wildcard over the system domain does.",
			scalar(@sans), (@sans == 1 ? '' : 's'), join(', ', @sans)
		);
	}

	mkfile_or_fail($self->kit->path($file), 0644, $content);
	return $file;
}

# }}}
# get_instance_count_for - Get the instance count for a given instance group
sub get_instance_count_for {
	my ($self, $instance_group) = @_;

	# The instance count is determined by the features chosen, but can be
	# overridden by params.  # Not sure if `ocfp` feature should also be able to
	# specify instance counts, but it currently does not.

	my $is_small_footprint = $self->want_feature('small-footprint');
	my %default_instance_counts = (
		'router'     => $is_small_footprint ? 1 :2,
		'tcp-router' => $is_small_footprint ? 1 :2,
		'scheduler'  => $is_small_footprint ? 1 :2,
	);
	my $instance_count_overrides = $self->_instance_count_overrides();
	return $instance_count_overrides->{$instance_group}//$default_instance_counts{$instance_group}//0;
}

# _env_trusted_certs - How the env changes meta.ocfp.certs.trusted
#
# Returns whether an env file replaces the kit's trusted list with
# (( replace )), and how many entries the env files add to it. Genesis
# merges the env files on their own before this hook runs, and that merge
# consumes (( replace )), so the raw env files are read to find it.
sub _env_trusted_certs {
	my ($self) = @_;
	my $path = 'meta.ocfp.certs.trusted';

	my $replaces = 0;
	for my $file ($self->env->actual_environment_files) {
		my $data = eval { load_yaml_file($file) };
		next unless ref($data) eq 'HASH';
		my $list = struct_lookup($data, $path);
		next unless ref($list) eq 'ARRAY' && @$list;
		$replaces = 1 if ($list->[0] // '') =~ /^\(\(\s*replace\s*\)\)$/;
	}

	my $entries = $self->env->lookup($path, []);
	return ($replaces, ref($entries) eq 'ARRAY' ? scalar(@$entries) : 0);
}

# validate_classic_features - Validate and process classic features
sub validate_classic_features {
	my ($self) = @_;

	# This will go through the raw features, validate them, and "mutate" them to accomplish the
	# desired processing flow.  It also checks params for dymnamic features.

	my @valid_features = (
		'bare',
		'partitioned-network',
		'haproxy',
		'no-haproxy', 'external-lb', # opt out of default-on haproxy
		'tls',
		'self-signed',
		'small-footprint',
		'compiled-releases',
		'source-releases',
		'resolute',
		'cflinuxfs3', 'cflinuxfs4', 'cflinuxfs4-default',
		'isolation-segments',
		'ssh-proxy-on-routers',
		'use-jammy',
		'no-tcp-routers',
		'blacksmith-integration',
		'trust-blacksmith-ca',
		'app-scheduler-integration',
		'app-autoscaler-integration',
		'prometheus-integration',
		'stratos-integration',
		'scs-integration',
		'uaa-admin-client',
		'windows-diego-cells',
		'vip',

		'nfs-volume-services', 'nfs-ldap', 'nfs-ldap-tls',
		'bosh-disk-volume-services',
		'juicefs-volume-services',
		'smb-volume-services',

		# Migration from v1
		'+migrated-v1-env',
		'+override-db-names',
		'v1-vm-types',
		'no-v1-vm-types',
		'v2-nats-credentials',

		# Blobstores:
		'aws-blobstore',   'azure-blobstore',   'gcp-blobstore',
		'minio-blobstore', 'stackit-blobstore', 'pve-blobstore',

		# Blobstore support:
		'blobstore-suffix', 'no-blobstore-suffix',

		# Databases:
		'local-postgres-db', 'local-mysql-db', 'postgres-db', 'mysql-db',
	);
	push @valid_features, 'aws-blobstore-iam' if $self->iaas eq 'aws';
	push @valid_features, 'gcp-use-access-key' if $self->iaas eq 'gcp';

	# This has already been validated, but we need to account for it # in the valid features list.
	if (my ($upgrade_feature) = grep { m{^cf-deployment-version-(?:.*)$} } @{$self->{raw_features}}) {
		push @valid_features, $upgrade_feature;
	}

	my $enable_service_discovery_resolution = {
		msg => "- automatically enabled in upstream cf-deployment now",
		replace => []
	};

	my %deprecated_features = ( # values: undef - not valid, [] - not needed, [feature,...] - replacement, {params => [xxx]} - moved to params
		'shield-dbs' => {msg => "in favour of BOSH add-ons", replace => []},
		'shield-blobstores' => {msg => "in favour of BOSH add-ons", replace => []},
		'omit-haproxy' => [],
		'local-blobstore' => [],
		'blobstore-webdav' => [],
		'container-routing-integrity' => [],
		'routing-api' => [],
		'loggregator-forwarder-agent' => [],
		'internal-blobstore' => [],
		'blobstore-aws' => ['aws-blobstore'],
		'blobstore-azure' => ['aws-blobstore'],
		'blobstore-gcp' => ['gcp-blobstore'],
		'db-external-mysql' => ['mysql-db'],
		'db-external-postgres' => ['postgres-db'],
		'internal-db' => ['local-postgres-db'],
		'db-internal-postgres' => ['local-postgres-db'],
		'db-internal-mysql' => ['local-mysql-db'],
		'local-db' => ['local-postgres-db'],
		'haproxy-tls' => ['haproxy', 'tls'],
		'haproxy-self-signed' => ['haproxy', 'self-signed'],
		'haproxy-notls' => ['haproxy'],
		'minimum-vms' => 'small-footprint',
		'blacksmith-integration' => ['trust-blacksmith-ca'],

		# Special Case:
		'azure' => {
			msg => "- it will automatically be applied when deploying via an Azure CPI",
			replace => []
		},
		'trust-blacksmith-ca' => {
			msg => "- it will automatically be applied if detected in secrets store",
			replace => []
		},

		'cflinuxfs2' => undef,
		'no-nats-tls' => undef,
		'local-ha-db' => {msg => "Consider using external High Availability databases instead"},
		'autoscaler' => {msg => "Use the 'cf-app-autoscaler' genesis kit"},
		'autoscaler-postgres' => {msg => "Use the 'cf-app-autoscaler' genesis kit"},
		'native-garden-runc' => {
			msg => "- garden-runc is the only runner cf-deployment ships, and the ".
			"native-garden-runc-runner ops file it used to select is gone",
			replace => []
		},

		# Service Discovery redundant features
		'app-bosh-dns' => $enable_service_discovery_resolution,
		'dns-service-discovery' => $enable_service_discovery_resolution,
		'enable-service-discovery' => $enable_service_discovery_resolution,
		'cf-deployment/operations/enable-service-discovery' => $enable_service_discovery_resolution,

		# cf-deployment features as named features
		'cf-deployment/operations/enable-smb-volume-service' => ['smb-volume-services'],
		'cf-deployment/operations/enable-nfs-volume-service' => ['nfs-volume-services'],
		'cf-deployment/operations/scale-to-one-az' => ['partitioned-network'],
		'cf-deployment/operations/enable-nfs-ldap' => ['nfs-ldap'],
		'cf-deployment/operations/enable-nfs-ldap-tls' => ['nfs-ldap-tls'],
	);

	# cflinuxfs4 used to select the stack; it is still accepted, but it changes
	# nothing now that cflinuxfs4 ships beside cflinuxfs5.
	my @warnings = ();
	push @warnings, sprintf(
		"The #y{cflinuxfs4} feature no longer changes anything, because ".
		"cflinuxfs4 is still installed alongside cflinuxfs5, which is now the ".
		"default stack. To keep cflinuxfs4 as the default stack, use the ".
		"#c{cflinuxfs4-default} feature instead."
	) if grep { $_ eq 'cflinuxfs4' } $self->features;

	$self->validate_features(
		valid_features      => \@valid_features,
		deprecated_features => \%deprecated_features,
		warnings            => \@warnings
	);
}

# }}}

# validate_ocfp_features - Validate OCFP features {{{
sub validate_ocfp_features {
	my ($self) = @_;
	# This will go through the raw features, validate them, and "mutate" them to accomplish the
	# desired processing flow.  It also checks params for dymnamic features.
	my @valid_features = (
		'ocfp', # OCFP is the only feature that is always enabled in OCFP environments
		'partitioned-network',
		'small-footprint',
		'source-releases',
		# Opt-in: include the vendored cf-deployment use-compiled-releases.yml.
		# That file targets xenial/jammy compiled tarballs and is intentionally
		# excluded by default on noble. Only add this feature when you are certain
		# the vendored file matches your stemcell and have not supplied an ocfp
		# compiled-release pin via env-level ops.
		'vendored-compiled-releases',
		# Opt-in: run on the ubuntu-resolute stemcell instead of ubuntu-noble.
		'resolute',
		# Opt-in: run on the ubuntu-jammy stemcell instead of ubuntu-noble.
		'use-jammy',
		'haproxy',
		'no-haproxy', 'external-lb', # opt out of default-on haproxy
		'self-signed',
		'cflinuxfs3', 'cflinuxfs4-default',
		'isolation-segments',
		'no-tcp-routers',
		'stratos-integration',
		'windows-diego-cells',
		'vip',

		'nfs-volume-services', 'nfs-ldap', 'nfs-ldap-tls',
		'bosh-disk-volume-services',
		'juicefs-volume-services',
		'smb-volume-services',

		# Blobstores:
		'+internal-blobstore', 'pve-blobstore',

		# Blobstore support:
		'blobstore-suffix', 'no-blobstore-suffix',

		# Databases:
		'+internal-db', # FIXME: Maybe allow mysql-db in the future?
	);
	push @valid_features, 'aws-blobstore-iam' if $self->iaas eq 'aws';
	push @valid_features, 'gcp-use-access-key' if $self->iaas eq 'gcp';

	# This has already been validated, but we need to account for it # in the valid features list.
	if (my ($upgrade_feature) = grep { m{^cf-deployment-version-(?:.*)$} } @{$self->{raw_features}}) {
		push @valid_features, $upgrade_feature;
	}

	my $ocfp_included_resolution = {
		msg => "- included as part of OCFP feature",
		replace => []
	};
	my $enable_service_discovery_resolution = {
		msg => "- automatically enabled in upstream cf-deployment now",
		replace => []
	};

	my %deprecated_features = ( # values: undef - not valid, [] - not needed, [feature,...] - replacement, {params => [xxx]} - moved to params
		'tls' => $ocfp_included_resolution,
		'app-scheduler-integration' => $ocfp_included_resolution,
		'app-autoscaler-integration' => $ocfp_included_resolution,
		'prometheus-integration' => $ocfp_included_resolution,
		'scs-integration' => $ocfp_included_resolution,
		'uaa-admin-client' => $ocfp_included_resolution,
		'ssh-proxy-on-routers' => $ocfp_included_resolution,
		'cflinuxfs4' => $ocfp_included_resolution,

		'blacksmith-integration' => {
			msg => "- was never implemented, and Blacksmith CA is now automatically trusted if detected in secrets store",
			replace => []
		},
		'trust-blacksmith-ca' => {
			msg => "- it will be automatically applied if detected in secrets store",
			replace => []
		},
		'compiled-releases' => {
			msg => "- it is the default behaviour in OCFP; to turn it off, use the ".
			"'source-releases' feature",
			replace => []
		},

		'cflinuxfs2' => undef,

		# Service Discovery redundant features
		'enable-service-discovery' => $enable_service_discovery_resolution,
		'cf-deployment/operations/enable-service-discovery' => $enable_service_discovery_resolution,

		# cf-deployment features as named features
		'cf-deployment/operations/enable-smb-volume-service' => ['smb-volume-services'],
		'cf-deployment/operations/enable-nfs-volume-service' => ['nfs-volume-services'],
		'cf-deployment/operations/scale-to-one-az' => ['partitioned-network'],
		'cf-deployment/operations/enable-nfs-ldap' => ['nfs-ldap'],
		'cf-deployment/operations/enable-nfs-ldap-tls' => ['nfs-ldap-tls'],
	);

	$self->validate_features(
		valid_features      => \@valid_features,
		deprecated_features => \%deprecated_features
	);

	# Handle OCFP blobstore selection
	if (!$self->want_feature('+internal-blobstore')) {
		# Add the iaas-specific blobstore feature
		my $type = $self->iaas;
		$type = "minio" if $type eq "vsphere"; # vsphere uses minio blobstore
		# PVE has no native object store. Default behaviour falls back to the
		# BOSH internal blobstore (WebDAV); operators with an S3-compatible
		# endpoint (RustFS, MinIO, etc.) provisioned alongside the bloc opt
		# in by adding `pve-blobstore` to features.
		if ($type eq "pve" && !$self->want_feature("pve-blobstore")) {
			$self->set_features($self->features, "+internal-blobstore");
		} elsif (-f $self->kit->path("overlay/blobstore/${type}.yml")) {
			# Only add the derived <iaas>-blobstore feature if it isn't already
			# requested explicitly; set_features() replaces (does not dedupe) the
			# list, so re-adding an explicit feature here yields a duplicate that
			# trips requested_blobstore()'s "Conflicting blobstore features" bail.
			$self->set_features($self->features, "${type}-blobstore")
				unless $self->want_feature("${type}-blobstore");
		} else {
			bail("OCFP blobstores are not supported on #c{$type} IaaS.");
		}
	}
	# Handle OCFP database selection
	if (!$self->want_feature('+internal-db')) {
		my $type = $self->iaas;
		# PVE has no managed DB service — fall back to BOSH internal db
		if ($type eq "pve") {
			$self->set_features($self->features, "+internal-db");
		} else {
			# Add the iaas-specific database feature
			$self->set_features(
				$self->features, 'postgres-db' # FIXME: Postgres is currently the only supported database for OCFP
			);
		}
	}
}

# }}}

sub requested_blobstore {
	my ($self) = @_;

	my @valid_blobstores = qw(
		+internal-blobstore  aws-blobstore  azure-blobstore
		stackit-blobstore    gcp-blobstore  minio-blobstore
		pve-blobstore
	);

	my @requested_blobstores = grep {in_array($_, @valid_blobstores)} $self->features;
	bail(
		"Conflicting blobstore features specified: %s",
		join(", ", @requested_blobstores)
	) if scalar(@requested_blobstores) > 1;
	return $requested_blobstores[0] // '+internal-blobstore';
}
sub requested_database {
	my ($self) = @_;

	my @valid_databases = qw(
		local-postgres-db local-mysql-db mysql-db  postgres-db
	);

	my @requested_databases = grep {in_array($_, @valid_databases)} $self->features;
	bail(
		"Conflicting database features specified: %s",
		join(", ", @requested_databases)
	) if scalar(@requested_databases) > 1;

	push(@requested_databases, 'local-postgres-db') unless scalar(@requested_databases);

	my $is_local = $self->wants_feature('+internal-db') // scalar(grep {$_ =~ /^local-/} @requested_databases);
	return ($requested_databases[0] =~ s/^(?:local-)?(.*?)-db$/$1/r, $is_local);
}

# _refuse_fog_external_blobstore - Bail when the cf-deployment tree in use
# still wires the external blobstore through the fog library. Before v59.0.0,
# upstream's use-external-blobstore.yml set `fog_connection:
# ((fog_connection))` on all twelve Cloud Controller buckets. Every blobstore
# overlay in this kit configures storage-cli instead and never defines that
# variable, so pairing the two renders a manifest that BOSH rejects with a
# config-server 404 for fog_connection on api, cc-worker, and scheduler. The
# tree is whichever one is on disk at render time (vendored, or swapped in by
# a cf-deployment-version-* feature), so read the ops file rather than trust a
# version number.
sub _refuse_fog_external_blobstore {
	my ($self, $feature) = @_;

	my $ops_path = $self->kit->path("cf-deployment/operations/use-external-blobstore.yml");
	return unless -f $ops_path;
	return unless slurp($ops_path) =~ /^[^#\n]*\bfog_connection\b/m;

	my ($custom_cf_version) = map {
		$_ =~ /^cf-deployment-version-(.*)$/ ? $1 : ()
	} @{$self->{raw_features} // []};
	my $tree = defined($custom_cf_version)
		? sprintf("cf-deployment #Y{v%s}, selected by the #c{cf-deployment-version-%s} feature,",
			$custom_cf_version, $custom_cf_version)
		: "cf-deployment tree vendored in this kit";
	my $remedy = defined($custom_cf_version)
		? sprintf("Remove #c{cf-deployment-version-%s} to render against the cf-deployment ".
			"this kit vendors, or name #Y{v59.0.0} or later in its place.",
			$custom_cf_version)
		: "The kit itself has to vendor cf-deployment #Y{v59.0.0} or later.";

	bail(
		"Environment #C{%s} requests the #c{%s} feature, but the %s ".
		"still wires the external blobstore through the deprecated fog library. ".
		"Its #c{operations/use-external-blobstore.yml} sets ".
		"#c{fog_connection: ((fog_connection))} on every Cloud Controller ".
		"bucket, while this kit configures those buckets for storage-cli and ".
		"never defines #c{fog_connection}. BOSH would refuse to render the ".
		"api, cc-worker, and scheduler instance groups, because the config ".
		"server has no #c{fog_connection} credential to hand them.\n\n".
		"cf-deployment moved the external blobstore from fog to storage-cli in ".
		"#Y{v59.0.0}. %s",
		$self->env->name, $feature, $tree, $remedy
	);
}

sub enable_external_blobstore {
	my ($self, $feature) = @_;

	my $type = $feature =~ s/-blobstore//r;

	$self->add_files(
		'overlay/blobstore/meta.yml',
		'overlay/blobstore/external.yml'
	);
	$self->_refuse_fog_external_blobstore($feature);
	$self->add_files('cf-deployment/operations/use-external-blobstore.yml');

	# The per-IaaS overlay merges after use-external-blobstore.yml, not before
	# it. Genesis builds the manifest with a single
	# `spruce merge --multi-doc --go-patch` over the file list in order, so a
	# go-patch document takes effect at its position rather than at the end.
	# use-external-blobstore.yml opens with a `remove` of cc/buildpacks,
	# cc/droplets, cc/packages, and cc/resource_pool on all three
	# cloud_controller jobs, which means anything an earlier overlay wired onto
	# those four hashes is deleted again before the manifest is finished. The
	# overlays carry the storage-cli connection_config now, so they have to come
	# after the removes to survive them.
	$self->add_files_if_exists("overlay/blobstore/${type}.yml");

	# Add specific operations for each blobstore type
	if ($type eq 'azure') {
		$self->add_files('cf-deployment/operations/use-azure-storage-blobstore.yml');

	} elsif ($type eq 'aws' && $self->want_feature('aws-blobstore-iam')) {
		$self->add_files('overlay/blobstore/aws-iam.yml')

	} elsif ($type eq 'gcp') {
		# cf-deployment removed use-gcs-blobstore-access-key.yml in v59.0.0,
		# when the external blobstore moved off the fog library onto
		# storage-cli. The upstream commit calls the access-key file
		# unsupported, and the GCS storage-cli provider takes only a service
		# account JSON key, so there is no ops file left to point this feature
		# at. Fail here rather than add_files() a path that is not on disk,
		# which would surface later as an opaque merge error.
		bail(
			"Environment #C{%s} requests the #c{gcp-use-access-key} feature, ".
			"which no longer\nhas an ops file behind it. cf-deployment removed ".
			"#c{operations/use-gcs-blobstore-access-key.yml}\nin #Y{v59.0.0}, ".
			"when the external blobstore moved off the deprecated fog\nlibrary ".
			"onto storage-cli. The GCS storage-cli provider authenticates with ".
			"a\nservice account JSON key, and does not accept Google Cloud ".
			"Storage HMAC access\nkeys at all.\n\n".
			"Remove #c{gcp-use-access-key} from the environment. #c{gcp-blobstore} ".
			"on its own\nthen takes the service account path, which reads the ".
			"#c{gcs_service_account_json_key}\ncredential. Populate that with the ".
			"JSON key of a service account holding object\nadmin on the four ".
			"blobstore buckets.",
			$self->env->name
		) if $self->want_feature('gcp-use-access-key');

		$self->add_files('cf-deployment/operations/use-gcs-blobstore-service-account.yml');
	}

	$self->add_files_if_wants('blobstore-suffix',
		"overlay/blobstore-suffix.yml"
	);
	return 1;
}

sub enable_requested_database {
	my ($self, $type, $local) = @_;

	if ($local) {
		# Local database setup
		# RISK: need to fix if we support more than postgress & mysql
		$self->add_files(
			$type eq 'postgres'
				? "cf-deployment/operations/use-postgres.yml"
				: "overlay/db/local-mysql-db.yml"
		);

		if ($self->want_feature('+override-db-names')) {
			$self->add_files_if_exists(
				"operations/db-override-names.yml",
				"operations/db-override-${type}-names.yml",
				"overlay/db/internal-overrides.yml"
			);
			$self->add_files_if_wants('+migrated-v1-env',
				"overlay/addons/migration-db-override-names.yml"
			);
		}
	} else {
		# External database setup
		$self->add_files(
			'cf-deployment/operations/use-external-dbs.yml',
			'operations/use-external-dbs-ports.yml',
			'overlay/db/external.yml',
			"overlay/db/external-${type}.yml"
		);
	}
	return 1;
}

sub enable_nfs_volume_services {
	my ($self) = @_;
	$self->add_files(
		"cf-deployment/operations/enable-nfs-volume-service.yml"
	);
	$self->add_files(
		"overlay/addons/nfs-volume-service.yml"
	) unless $self->want_feature("bare");

	$self->add_files_if_wants(qr/^nfs-ldap(-tls)?$/,
		"cf-deployment/operations/enable-nfs-ldap.yml"
	);
	# OCFP reads the LDAP settings from Vault (ocfp/nfs-ldap-data.yml) and
	# writes them straight into the nfsv3driver properties, so the params and
	# bosh-variables this overlay declares would go unused there.
	$self->add_files_if_wants(qr/^nfs-ldap(-tls)?$/,
		"overlay/addons/nfs-ldap.yml"
	) unless $self->want_feature("ocfp");

	# OCFP always takes the LDAP CA from the ca key of the nfs/ldap secret
	# (ocfp/nfs-ldap.yml), so the CA this overlay generates would go unused.
	if ($self->want_feature("nfs-ldap-tls") && !$self->want_feature("ocfp")) {
		$self->add_files("overlay/addons/nfs-ldap-tls.yml");

		# Remove generative variable if user provided custom CA cert
		if ( exists $self->env->params->{"nfs-ldap-ca-cert-ca"} ) {
			my $remove_ops_file = "operations/dynamic/remove-unused-nfs-ldap-ca-cert.yml";
			mkfile_or_fail( $self->kit->path($remove_ops_file), 0644,
				"--- # Remove unused variables\n" .
				$self->_gopatch_remove("/variables/name=nfs-ldap-ca-cert")
			);
			$self->add_files($remove_ops_file);
		}
	}
	return 1;
}

# _wants_nfs_ldap - True when NFS volume services should authenticate through
# LDAP.  nfs-ldap-tls is LDAP over TLS, so it counts without nfs-ldap.
sub _wants_nfs_ldap {
	my ($self) = @_;
	return $self->want_feature("nfs-ldap") || $self->want_feature("nfs-ldap-tls");
}

sub enable_bosh_disk_volume_services {
	my ($self) = @_;
	$self->add_files(
		"overlay/addons/bosh-disk-volume-service.yml"
	);
	return 1;
}

sub enable_windows_diego_cells {
	my ($self, $compiled_releases) = @_;

	$self->add_files(
		"cf-deployment/operations/windows2019-cell.yml",
		"cf-deployment/operations/use-online-windows2019fs.yml",
		"cf-deployment/operations/use-latest-windows2019-stemcell.yml",
	);
	if ($compiled_releases) {
		$self->add_files_if_exists(
			"cf-deployment/operations/use-compiled-releases-windows.yml",
			"overlay/override-releases/compiled-windows.yml"
		);
	} else {
		$self->add_files(
			"overlay/override-releases/source-windows.yml"
		);
	}
	$self->add_files("overlay/windows.yml") unless $self->want_feature("bare");
	return 1;
}

# _resolve_haproxy_default - IaaS-aware haproxy default with explicit override {{{
sub _resolve_haproxy_default {
	my ($self) = @_;

	my %opt_out = map { ($_ => 1) } qw/no-haproxy external-lb omit-haproxy/;
	my @current = $self->features;
	my ($opt_out_marker) = grep { $opt_out{$_} } @current;
	my $has_haproxy = grep { $_ eq 'haproxy' } @current;

	bail(
		"Conflicting features: environment #C{%s} lists both #c{haproxy} and ".
		"#c{%s}.\nKeep #c{haproxy} to deploy the kit-managed haproxy, or keep ".
		"#c{%s} to expose\nthe routers for an external load balancer -- not both.",
		$self->env->name, $opt_out_marker, $opt_out_marker
	) if $has_haproxy && $opt_out_marker;

	# On aws, gcp, and azure the platform load balancer fronts the routers, so
	# haproxy defaults to opt-out there; on all other IaaSes it defaults to on.
	my $iaas_defaults_off = ($self->iaas // '') =~ /^(aws|gcp|azure)$/;

	if ($opt_out_marker || ($iaas_defaults_off && !$has_haproxy)) {
		# No haproxy: strip it so no ops file / static IP is added. Drop the
		# opt-out markers themselves; they are not real ops features and would
		# otherwise hit the "Unknown feature" dispatch branch.
		$self->set_features(grep { $_ ne 'haproxy' && !$opt_out{$_} } @current);
		return;
	}

	# Default-on: add haproxy unless explicitly requested already (no double-add).
	$self->set_features(@current, 'haproxy') unless $has_haproxy;
	return;
}

# }}}

sub _process_common_positional_features {
	my ($self, $feature) = @_;

	# HAProxy and related features
	if ( $feature eq "haproxy" ) {
		$self->add_files("overlay/routing/haproxy.yml");
		# OCFP: default haproxy_vm_type to the kit-generated <env>.<type>.vm-haproxy
		# (the base overlay's bare "haproxy" does not exist in a kit-populated
		# cloud-config). Added after the base overlay so it wins the merge.
		$self->add_files("ocfp/routing/haproxy.yml") if $self->want_feature('ocfp');
		$self->add_files(
			'overlay/routing/haproxy-public-network.yml'
		) if $self->env->params->{cf_lb_network};

		if ($self->want_feature("tls") || $self->want_feature('ocfp')) {
			$self->add_files("overlay/routing/haproxy-tls.yml");
			$self->add_files(
				'overlay/routing/haproxy-provided-cert.yml'
			) unless $self->want_feature("self-signed");
		}
		$self->add_files_if_wants('small-footprint',
			"overlay/routing/haproxy-small-footprint.yml"
		);

	} elsif ($feature eq "ssh-proxy-on-routers") {
		$self->add_files("overlay/addons/ssh-proxy-on-routers.yml");

	} elsif ($feature eq "no-tcp-routers") {
		$self->add_files("overlay/addons/no-tcp-routers.yml");

	} elsif ($feature eq "cflinuxfs3") {
		$self->add_files("operations/use-cflinuxfs3.yml");

	# cflinuxfs5 is the default stack, and cflinuxfs4 stays installed beside
	# it; this keeps cflinuxfs4 as the stack for apps that do not pin one.
	} elsif ($feature eq "cflinuxfs4-default") {
		$self->add_files("cf-deployment/operations/set-cflinuxfs4-default-stack.yml");

	# Handle cf-deployment ops files
	} elsif ($feature =~ /^cf-deployment\/operations\//) {
		bail(
			"Invalid cf-deployment operation requested: #c{$feature}"
		) unless -f $self->kit->path("$feature.yml");
		$self->add_files("$feature.yml");

	# cf-deployment version override is resolved early in perform() by
  # handle_custom_cf_versions(), which fetches the requested upstream
  # cf-deployment and swaps the kit's ./cf-deployment tree in place.
  # It contributes no merge file here -- accept it as a no-op so this
  # dispatch chain does not treat it as an unknown feature.
	} elsif ($feature =~ /^cf-deployment-version-/) {
		# no-op (handled in handle_custom_cf_versions)

	} elsif ($feature =~ /^(no-haproxy|external-lb|omit-haproxy)$/) {
		# HAProxy opt-out markers. _resolve_haproxy_default() consumes these to
		# suppress the haproxy overlay/static IP; the features hook preserves
		# them in the resolved list so every hook can detect the opt-out. Accept
		# them here as a no-op so this dispatch does not treat them as unknown.

	} else {
		bail("Unknown feature: $feature. Please check your environment file.");
	}

	return 1;
}

# _add_trusted_certs - Automatically trust the Blacksmith CA if it has been
# deposited in the exodus store, mirroring the org/blacksmith CA detection
# process_ocfp_features() performs for OCFP environments. The classic
# 'trust-blacksmith-ca' feature flag is deprecated in favour of this
# automatic detection (there is no classic equivalent of org CA trust --
# that overlay is OCFP-only).
sub _add_trusted_certs {
	my ($self) = @_;
	my $env = $self->env;

	if ($env->vault->has($env->exodus_mount.$env->name."/blacksmith","blacksmith_ca")) {
		$self->add_files("overlay/addons/trust-blacksmith-ca.yml");
		$self->add_files("overlay/addons/trust-blacksmith-ca-cflinuxfs3.yml")
			if $self->want_feature("cflinuxfs3");
	}
	return 1;
}

sub _add_app_autoscaler_releases {
	my ($self) = @_;
	# If cf-app-autoscaler integration is enabled, we need to dynamically
	# generate a stringified JSON block containing the release versions
	# that the autoscaler needs to be able to work with.
	if ($self->want_feature('app-autoscaler-integration') || $self->want_feature('ocfp')) {
		# Using our list of files, we need to merge them without evaluation,
		# then cherry-pick the releases block.
		my @autoscaler_releases = qw/bosh-dns-aliases routing loggregator-agent bpm/;
		my @spruce_opts = qw/--skip-eval -m --go-patch --fallback-append --cherry-pick releases/;
		my ($out, $rc, $err) = $self->spruce_merge(@spruce_opts,$self->{files}->@*);
		bail(
			"Failed to merge spruce files to determine releases for app-autoscaler integration: %s", $err//$out
		) if $rc;

		# Get the array of releases, and select only the ones we care about
		# for the app-autoscaler integration.
		my $releases = load_yaml($out);
		my @releases = grep {
			my $name = $_->{name};
			in_array($name, @autoscaler_releases);
		} $releases->{releases}->@*;

		# Create a dynamic file containing the array of releases to stuff into exodus data.
		my $file = $self->kit->path("overlay/dynamic/autoscaler-releases.yml");
		save_to_yaml_file({exodus => {app_autoscaler_releases => \@releases}}, $file);
		$self->add_files("overlay/dynamic/autoscaler-releases.yml");
	}
}


sub _instance_group_translations {
	return {
		'cell' => 'diego_cell',
		'diego' => 'scheduler',
		'bbs' => 'diego_api',
		'loggregator' => 'log_api',
		'postgres' => 'database',
		'blobstore' => 'singleton_blobstore',
		'windows_diego_cell' => 'windows2019_cell'
	};
}

sub _is_instance_group {
	return {map {($_,1)} qw{
		api cc-worker credhub database diego-api diego-cell doppler errand haproxy
		log-api log-cache nats rotate-cc-database-key router tcp-router scheduler
		singleton-blobstore smoke-tests uaa windows2019-cell
	}};
}

1;
# vim: set ts=2 sw=2 sts=2 noet foldmethod=marker foldlevel=1 nu
