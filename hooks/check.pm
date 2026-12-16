package Genesis::Hook::Check::CF v4.0.0;

use v5.20;
use warnings;    # Genesis min perl version is 5.20

# Only needed for development
BEGIN { push @INC, $ENV{GENESIS_LIB} ? $ENV{GENESIS_LIB} : $ENV{HOME} . '/.genesis/lib' }

use parent qw(Genesis::Hook::Check);

use Genesis qw/info error bail new_enough/;

sub init {
	my $class = shift;
	my $obj   = $class->SUPER::init(@_);
	$obj->check_minimum_genesis_version('3.1.0');
	return $obj;
}

sub perform {
	my ($self) = @_;

	my $ok = 1;

	# Run all component checks
	$ok = 0 unless $self->check_version_compatibility();
	$ok = 0 unless $self->check_cloud_config();
	$ok = 0 unless $self->check_runtime_config();
	$ok = 0 unless $self->check_environment();
	$ok = 0 unless $self->check_juicefs_volume_services();

	return $self->done($ok);
}

sub check_cloud_config {
	my ($self) = @_;

	# For now, we're just going to check that there is a cloud config, but
	# ideally we should check that the cloud config contains all the required
	# properties for this deployment.
	#
	# DISCUSS: Since we now generate the cloud config from the kit, and genesis
	# is responsible for uploading it at deployment time, do we even need to
	# check for the cloud config or validate its contents?

	$self->start_check('cloud-config');
	return $self->check_result( 'cloud-config', 'skipped', 'OCFP env manages its own cloud-config' )
	  if $self->is_ocfp;
	return $self->check_result( 'cloud-config', 'failed', 'no cloud config found' )
	  unless $self->env->has_config('cloud');
	return $self->check_result('cloud-config');
}

sub check_runtime_config {
	my ($self) = @_;

	$self->start_check('runtime-config');

	return $self->check_result( 'runtime-config', 'failed', 'no runtime config found' )
	  unless $self->env->has_config('runtime');

	$self->has_entry( 'runtime-config', 'job', 'bosh-dns' );

	#FIXME: Need to ensure the job is for the target stemcell os
	return $self->check_result('runtime-config');
}

# TODO: How to handle not yet deployed?
sub check_version_compatibility {
	my ($self) = @_;
	return 1 unless keys $self->exodus_data->%*;
	my $last_version = $self->exodus_data->{kit_id};
	if ($last_version) {
		$last_version = $self->exodus_data->{kit_id} =~ m{ / (\d+\.\d+\.\d+(?:-rc\.?\d+))};
	}
	elsif ( $last_version = $self->exodus_data->{kit_version} ) {
		if ( $last_version =~ m{(\d+\.\d+\.\d+(?:-rc\.?\d+)?)} ) {
			$last_version = $1;
		}
		else {
			return 1;    # probably a dev version or `latest`
		}
	}
	else {
		bail(
'Previous deploy detected, but cannot determine version - please deploy with v1.10.5 or manually confirm the kit version in exodus'
		);
	}

	if ( !new_enough( $last_version, "2.0.0-rc0" ) ) {
		$self->start_check('version upgrade compatibility');
		if ( !new_enough( $last_version, "1.10.1" ) ) {
			return $self->check_result( 'version upgrade compatibility',
				'failed', 'please upgrade to at least cf kit 1.10.1 before upgrading to v2.x.x' );
		}
	}
	return 1;
}

sub check_environment {
	my ($self) = @_;

	$self->start_check('environment');
	my $retired_params = [
		'api_domain',                'default_app_memory',
		'default_app_disk_in_mb',    'default_stack',
		'uaa_lockout_failure_count', 'uaa_lockout_window',
		'uaa_lockout_time',          'uaa_refresh_token_validity',
		'grootfs_reserved_space',    'vm_strategy',
		'max_log_lines_per_second'
	];

	# Check for retired parameters
	my @retired_params_found = ();
	foreach my $param (@$retired_params) {
		$self->has_entry( 'environment', 'params', $param, retired => 1 )
			if ( $self->env->defines("params.$param") );
	}

	# Can't use params availability_zones or randomize_az_placement if using bare feature
	if ($self->want_feature('bare')) {
		$self->has_entry('environment', 'params', 'availability_zones',
			retired => 1, msg => 'availability_zones is not supported with bare feature'
		);
		$self->has_entry('environment', 'params', 'randomize_az_placement',
			retired => 1, msg => 'randomize_az_placement is not supported with bare feature'
		);
	}

	return $self->check_result('environment');
}

# check_juicefs_volume_services - The JuiceFS link the cells consume
# The overlay reads the shared link's deployment and name, the driver's
# uid:gid, and the release version from the exodus data of the JuiceFS
# environment that params.juicefs_deployment_env and
# params.juicefs_deployment_type name.  That environment publishes them only
# once it has deployed with its cf-volume-service feature.
sub check_juicefs_volume_services {
	my ($self) = @_;
	return 1 unless $self->want_feature('juicefs-volume-services');

	$self->start_check('juicefs volume services');

	my $jfs_env  = scalar($self->env->lookup('params.juicefs_deployment_env', $self->env->name));
	my $jfs_type = scalar($self->env->lookup('params.juicefs_deployment_type', 'juicefs'));
	my $slug     = "$jfs_env/$jfs_type";

	my @errors;
	my $exodus = eval { scalar($self->env->exodus_lookup('.', undef, $slug)) };
	if ($@) {
		push @errors, "could not read JuiceFS exodus data under $slug: $@";
	} elsif (ref($exodus) ne 'HASH') {
		push @errors, "no JuiceFS exodus data under $slug, so deploy that JuiceFS ".
			"environment with its cf-volume-service feature first";
	} else {
		my @missing = grep {
			!defined($exodus->{$_}) || ref($exodus->{$_}) || $exodus->{$_} eq ''
		} map {"cf_volume_service_$_"} qw/deployment link all_squash release_version/;
		push @errors, sprintf(
			"the JuiceFS exodus data under %s is missing %s, so redeploy that ".
			"environment with its cf-volume-service feature",
			$slug, join(', ', @missing)
		) if @missing;
	}

	my $port = scalar($self->env->lookup('params.juicefs_driver_port', undef));
	push @errors, "params.juicefs_driver_port must be a number from 1024 to 65535"
		if defined($port) && (ref($port) || $port !~ /^[0-9]+$/ || $port < 1024 || $port > 65535);

	my $cell_groups = scalar($self->env->lookup('params.juicefs_cell_instance_groups', undef));
	if (defined($cell_groups)) {
		if (ref($cell_groups) ne 'ARRAY') {
			push @errors, "params.juicefs_cell_instance_groups must be a list of instance group names";
		} else {
			my @bad = grep { ref($_) || !defined($_) || $_ !~ /^[a-z0-9][a-z0-9_-]*$/ || $_ eq 'diego-cell' } @$cell_groups;
			push @errors, sprintf(
				"params.juicefs_cell_instance_groups must name instance groups other than diego-cell, ".
				"in lowercase letters, digits, hyphens, and underscores, and cannot hold %s",
				join(', ', map { defined($_) && !ref($_) ? "'$_'" : 'a non-name' } @bad)
			) if @bad;
		}
	}

	return $self->check_result('juicefs volume services', 'failed', join('; ', @errors)) if @errors;
	return $self->check_result('juicefs volume services', 'passed');
}

1;

# vim: set ts=2 sw=2 sts=2 noet fdm=marker foldlevel=1:
