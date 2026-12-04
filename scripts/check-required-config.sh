#!/bin/sh
# Guard against slimming cuts silently dropping a kernel feature smolvm relies on.
#
# The libkrunfw arch configs are periodically trimmed to shrink the guest kernel.
# A trim that drops a required symbol still BUILDS fine, so the per-arch build CI
# can't catch it — that is exactly how the x86_64 virtio-GPU/DRM stack got removed
# while aarch64 kept it, breaking `smolvm --gpu` (`/dev/dri` absent) on x86_64.
#
# This check runs on every push/PR (no kernel build, no GPU hardware) and fails
# loudly if any REQUIRED symbol is missing from any guest arch config. Add a line
# here whenever a guest feature depends on a specific CONFIG symbol.
set -u

# Guest arch configs that ship to users. (SEV/TDX/riscv variants are derived or
# experimental and intentionally excluded.)
#
# The Windows config is maintained by hand and has no build job in CI, so it is
# the one most likely to drift: it silently lacked the entire netfilter menu
# while the other two carried it, which is the only reason this list covers it.
# Build jobs also pass the resolved .config, so unmet dependencies cannot make
# a source-config assertion pass while silently removing the feature at build.
if [ "$#" -eq 0 ]; then
	set -- config-libkrunfw_x86_64 config-libkrunfw_aarch64 config-libkrunfw-windows_x86_64
fi

# "EXACT_CONFIG_LINE|why it is required" — one per line.
#
# A symbol whose dependencies are unmet is dropped by `make olddefconfig` without
# a warning, so listing a leaf option is not enough — the framework symbol it
# hangs off has to be required here too, or the leaf vanishes at build time.
REQUIRED='CONFIG_DRM=y|virtio-GPU DRM core; without it /dev/dri is absent and --gpu is broken
CONFIG_DRM_VIRTIO_GPU=y|virtio-GPU driver; provides card0/renderD128 for --gpu
CONFIG_NETFILTER=y|netfilter core; gates the whole menu, so its absence drops every option below
CONFIG_NF_TABLES=y|nftables; the backend iptables-nft and kube-proxy write rules through
CONFIG_NETFILTER_XTABLES=y|xtables match/target infrastructure used by iptables-legacy
CONFIG_NETFILTER_ADVANCED=y|advanced netfilter matches; gates the ipset match below
CONFIG_NETFILTER_NETLINK=y|netfilter netlink; ipset userspace configures sets through it
CONFIG_NETFILTER_XT_MATCH_LIMIT=y|limit match; K3s policy logging rules fail to install without it
CONFIG_NETFILTER_XT_TARGET_NFLOG=y|NFLOG target; required by the policy controller drop-logging rules
CONFIG_NETFILTER_NETLINK_LOG=y|netfilter logging backend used by NFLOG
CONFIG_NF_CT_NETLINK=y|conntrack netlink; kube-proxy removes stale service connections through it
CONFIG_IP_SET=y|ipset core; K3s skips network-policy enforcement without it
CONFIG_IP_SET_HASH_IP=y|hash:ip sets; network policies select pod addresses with them
CONFIG_IP_SET_HASH_NET=y|hash:net sets; network policies match ipBlock CIDRs with them
CONFIG_NETFILTER_XT_SET=y|iptables set match; enforces the policy address sets
CONFIG_BRIDGE=y|Linux bridges; connects pods through the CNI bridge
CONFIG_BRIDGE_NETFILTER=y|bridge netfilter hooks; required by bridged policy matches
CONFIG_NETFILTER_XT_MATCH_PHYSDEV=y|bridged pod traffic matching used by network policies
CONFIG_IP_NF_IPTABLES=y|iptables IPv4 tables
CONFIG_IP6_NF_IPTABLES=y|iptables IPv6 tables
CONFIG_NF_CONNTRACK=y|connection tracking; NAT and stateful matches depend on it
CONFIG_NF_CONNTRACK_MARK=y|conntrack marks; nft "ct mark" rules (connmark-based routing) fail without it
CONFIG_NF_NAT=y|NAT; translates service virtual IPs to endpoint addresses
CONFIG_NFT_NUMGEN=y|numgen expression; kube-proxy spreads traffic across endpoints with it
CONFIG_NFT_FIB_INET=y|fib expression; kube-proxy classifies local vs forwarded traffic with it
CONFIG_VXLAN=y|VXLAN overlay; pod networking backends tunnel over it
CONFIG_ANDROID_BINDER_IPC=y|Binder IPC; the Android emulator and Android containers cannot start without it
CONFIG_ANDROID_BINDERFS=y|binderfs; Android mounts its binder devices from it instead of static /dev nodes
CONFIG_DMABUF_HEAPS=y|DMA-BUF heaps framework; gates the system heap below
CONFIG_DMABUF_HEAPS_SYSTEM=y|system DMA-BUF heap (/dev/dma_heap/system); Android graphics buffers are allocated from it
CONFIG_PSI=y|pressure stall information (/proc/pressure); Android lmkd and systemd-oomd read memory pressure from it
CONFIG_XFS_FS=y|xfs; a disk too large for ext4 to format in reasonable time is formatted xfs
CONFIG_POSIX_MQUEUE=y|POSIX message queues; a container runtime mounts /dev/mqueue from it, so every docker run fails without it'

fail=0
for cfg in "$@"; do
	if [ ! -f "$cfg" ]; then
		echo "  FAIL  $cfg: file not found"
		fail=1
		continue
	fi
	# IFS split on newline only so reasons may contain spaces.
	OLDIFS=$IFS
	IFS='
'
	for entry in $REQUIRED; do
		IFS=$OLDIFS
		sym=${entry%%|*}
		reason=${entry#*|}
		if grep -qxF "$sym" "$cfg"; then
			echo "  ok    $cfg: $sym"
		else
			echo "  FAIL  $cfg: missing '$sym' — $reason"
			fail=1
		fi
		IFS='
'
	done
	IFS=$OLDIFS
done

if ! sh scripts/check-live-resize-config.sh config-libkrunfw_x86_64; then
	fail=1
fi

if [ "$fail" -ne 0 ]; then
	echo "Required guest kernel config symbols are missing (see above)." >&2
	exit 1
fi
echo "All required guest kernel config symbols present."
