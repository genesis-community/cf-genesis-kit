package spec_test

import (
	"path/filepath"
	"runtime"

	. "github.com/genesis-community/testkit/v2/testing"
	. "github.com/onsi/ginkgo/v2"
	. "github.com/onsi/gomega"
)

var _ = BeforeSuite(func() {
	_, filename, _, _ := runtime.Caller(0)
	KitDir, _ = filepath.Abs(filepath.Join(filepath.Dir(filename), "../"))
})

var _ = Describe("Interal Kit", func() {

	Test(Environment{
		Name:          "bare",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	// ROUTING
	Test(Environment{
		Name:          "haproxy",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "haproxy-tls",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CredhubVars:   "haproxy-tls",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "haproxy-self-signed",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	// DB
	Test(Environment{
		Name:          "mysql-db",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "postgres-db",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	// BLOBSTORE
	Test(Environment{
		Name:          "blobstore-aws",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CredhubVars:   "aws",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "blobstore-aws-with-suffix",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CredhubVars:   "aws",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "blobstore-aws-no-suffix",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CredhubVars:   "aws",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "blobstore-gcp",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CredhubVars:   "gcp",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "blobstore-azure",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CredhubVars:   "azure",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "blobstore-minio",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CredhubVars:   "minio",
		CPI:           "aws",
	})
	// FEATURES
	Test(Environment{
		Name:          "container-routing-integrity",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "native-garden-runc",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "loggregator-forwarder-agent",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "dns-service-discovery",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "routing-api",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "app-autoscaler-integration",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "small-footprint",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "availability-zones",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "azure",
		CloudConfig:   "azure",
		RuntimeConfig: "dns",
		CredhubVars:   "azure",
		CPI:           "azure",
	})
	Test(Environment{
		Name:          "cflinuxfs4-default",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "cflinuxfs4",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "no-tcp-routers",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "router-synergy",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "override-vm-types-and-counts",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "override-vm-types-and-counts-old-names",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "upgrading-to-v2",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		Exodus:        "v1",
	})
	Test(Environment{
		Name:          "upgraded-from-v1",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		Exodus:        "migrated",
	})
	Test(Environment{
		Name:          "upgrade-from-v1-with-db-override-names",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		Exodus:        "migrated",
	})
	Test(Environment{
		Name:          "upgrading-to-v2-with-204-overrides",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		Exodus:        "v1",
	})
	Test(Environment{
		Name:          "upgraded-from-v1-with-204-overrides",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		Exodus:        "migrated",
	})
	Test(Environment{
		Name:          "compiled-releases",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	// source-releases keeps the releases uncompiled, so the director
	// compiles them, in place of the kit's compiled-release overrides.
	Test(Environment{
		Name:          "source-releases",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "resolute",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "resolute-pve",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		CredhubVars:   "haproxy-tls",
		Exodus:        "ocfp-pve",
	})
	Test(Environment{
		Name:          "resolute-compiled-releases",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		OutputMatchers: OutputMatchers{
			GenesisAddSecrets: ContainSubstring("compiled releases are built for ubuntu-noble"),
			GenesisCheck:      ContainSubstring("compiled releases are built for ubuntu-noble"),
			GenesisManifest:   ContainSubstring("compiled releases are built for ubuntu-noble"),
		},
	})
	Test(Environment{
		Name:          "resolute-stemcell-without-feature",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		OutputMatchers: OutputMatchers{
			GenesisAddSecrets: ContainSubstring("Enable the feature and remove that parameter"),
			GenesisCheck:      ContainSubstring("Enable the feature and remove that parameter"),
			GenesisManifest:   ContainSubstring("Enable the feature and remove that parameter"),
		},
	})
	// use-jammy moves the stemcell to ubuntu-jammy, so it cannot be combined
	// with resolute, and the noble-compiled vendored releases cannot match it.
	Test(Environment{
		Name:          "use-jammy-resolute",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		OutputMatchers: OutputMatchers{
			GenesisAddSecrets: ContainSubstring("Remove one of the two features"),
			GenesisCheck:      ContainSubstring("Remove one of the two features"),
			GenesisManifest:   ContainSubstring("Remove one of the two features"),
		},
	})
	Test(Environment{
		Name:          "use-jammy-vendored-compiled-releases",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		Exodus:        "ocfp-pve",
		OutputMatchers: OutputMatchers{
			GenesisAddSecrets: ContainSubstring("vendored compiled releases are built for ubuntu-noble"),
			GenesisCheck:      ContainSubstring("vendored compiled releases are built for ubuntu-noble"),
			GenesisManifest:   ContainSubstring("vendored compiled releases are built for ubuntu-noble"),
		},
	})
	Test(Environment{
		Name:          "use-jammy-pve",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		Exodus:        "ocfp-pve",
		OutputMatchers: OutputMatchers{
			GenesisAddSecrets: ContainSubstring("feature is not supported on PVE"),
			GenesisCheck:      ContainSubstring("feature is not supported on PVE"),
			GenesisManifest:   ContainSubstring("feature is not supported on PVE"),
		},
	})
	Test(Environment{
		Name:          "use-jammy-compiled-releases",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		OutputMatchers: OutputMatchers{
			GenesisAddSecrets: ContainSubstring("compiled releases are built for ubuntu-noble, and"),
			GenesisCheck:      ContainSubstring("compiled releases are built for ubuntu-noble, and"),
			GenesisManifest:   ContainSubstring("compiled releases are built for ubuntu-noble, and"),
		},
	})
	Test(Environment{
		Name:          "compiled-windows-releases",
		CloudConfig:   "aws", //"azure",
		RuntimeConfig: "dns",
		CPI:           "aws", //"azure",
	})
	Test(Environment{
		Name:          "windows-and-smb-support",
		CloudConfig:   "aws", //"gcp",
		RuntimeConfig: "dns",
		CPI:           "aws", //"gcp",
	})
	Test(Environment{
		Name:          "isolation-segments",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CredhubVars:   "isolation-segments-addl-certs",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "isolation-segments-extended",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CredhubVars:   "isolation-segments-nfs",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "nfs-ldap-tls-isolation-segments",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CredhubVars:   "nfs-ldap-tls",
		CPI:           "aws",
	})
	Test(Environment{
		Name:          "ocfp-isolation-segments",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		CredhubVars:   "ocfp-isolation-segments-addl-certs",
		Exodus:        "ocfp-isolation-segments",
	})
	// TRUSTED CERTIFICATES
	Test(Environment{
		Name:          "trust-blacksmith-ca",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		Exodus:        "trust-blacksmith-ca",
	})
	Test(Environment{
		Name:          "ocfp-trusted-certs",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		CredhubVars:   "haproxy-tls",
		Exodus:        "ocfp-trusted-certs",
	})
	Test(Environment{
		Name:          "ocfp-haproxy-ca",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		Exodus:        "ocfp-haproxy-ca",
	})
	Test(Environment{
		Name:          "ocfp-haproxy-ca-replaced",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		Exodus:        "ocfp-haproxy-ca-replaced",
	})
	// VOLUME SERVICES
	Test(Environment{
		Name:          "ocfp-nfs-volume-services",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		CredhubVars:   "haproxy-tls",
		Exodus:        "ocfp-nfs-volume-services",
	})
	Test(Environment{
		Name:          "ocfp-nfs-ldap",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		CredhubVars:   "haproxy-tls",
		Exodus:        "ocfp-nfs-ldap",
	})
	Test(Environment{
		Name:          "ocfp-nfs-isolation-segments",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		CredhubVars:   "haproxy-tls",
		Exodus:        "ocfp-nfs-isolation-segments",
	})
	Test(Environment{
		Name:          "ocfp-nfs-ldap-isolation-segments",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		CredhubVars:   "haproxy-tls",
		Exodus:        "ocfp-nfs-ldap-isolation-segments",
	})
	Test(Environment{
		Name:          "ocfp-nfs-tls-isolation-segments",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		CredhubVars:   "haproxy-tls",
		Exodus:        "ocfp-nfs-tls-isolation-segments",
	})
	// The juicefs-volume-services feature puts the JuiceFS volume driver on
	// the Diego cells and on every isolation segment, and reads the JuiceFS
	// environment's shared link from its exodus data.  Until that
	// environment has deployed, the check says so.
	Test(Environment{
		Name:          "juicefs-volume-services",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		Exodus:        "juicefs-volume-services",
	})
	Test(Environment{
		Name:          "juicefs-volume-services-isolation-segments",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		Exodus:        "juicefs-volume-services-isolation-segments",
	})
	// An extra cell group that the environment adds with its own ops file
	// takes the driver when params.juicefs_cell_instance_groups names it.
	Test(Environment{
		Name:          "juicefs-volume-services-cell-groups",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		Exodus:        "juicefs-volume-services-cell-groups",
		Ops:           []string{"diego-cell-b"},
	})
	// The group may come after the feature in the list, since the driver
	// lands after every other ops file.
	Test(Environment{
		Name:          "juicefs-volume-services-cell-groups-late-ops",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		Exodus:        "juicefs-volume-services-cell-groups-late-ops",
		Ops:           []string{"diego-cell-b"},
	})
	Test(Environment{
		Name:          "ocfp-juicefs-volume-services",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		CredhubVars:   "haproxy-tls",
		Exodus:        "ocfp-juicefs-volume-services",
	})
	// The OCFP path adds the environment's own ops files last, so a cell
	// group that one of them creates still has to take the driver.
	Test(Environment{
		Name:          "ocfp-juicefs-volume-services-cell-groups",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		CredhubVars:   "haproxy-tls",
		Exodus:        "ocfp-juicefs-volume-services-cell-groups",
		Ops:           []string{"diego-cell-b"},
	})
	Test(Environment{
		Name:          "juicefs-volume-services-no-juicefs",
		CloudConfig:   "aws",
		RuntimeConfig: "dns",
		CPI:           "aws",
		OutputMatchers: OutputMatchers{
			GenesisAddSecrets: ContainSubstring("juicefs-volume-services-no-juicefs/juicefs"),
			GenesisCheck: And(
				ContainSubstring("no JuiceFS exodus data under"),
				ContainSubstring("juicefs-volume-services-no-juicefs/juicefs"),
				ContainSubstring("cf-volume-service feature first"),
			),
			GenesisManifest: ContainSubstring("juicefs-volume-services-no-juicefs/juicefs"),
		},
	})
	// Test(Environment{
	// 	Focus:       true,
	// 	Name:        "nfs-volume-services",
	// 	CloudConfig: "aws",
	// 	CPI:         "aws",
	// })
})
