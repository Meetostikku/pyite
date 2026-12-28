// SPDX-License-Identifier: (GPL-2.0-only OR MIT)
/* xdp_drop_9999: the smallest useful XDP program, for the k8s-ebpf labs (PYITE).
 *
 * It runs on every packet a network interface receives, before the kernel builds its socket buffer (sk_buff),
 * and answers with a verdict: XDP_DROP (throw the packet away) or XDP_PASS (hand it to the normal stack).
 * This one drops IPv4 UDP packets to destination port 9999 and passes everything else, counting both in the
 * per-CPU array map xdp_stats (key 0 = passed, key 1 = dropped).
 *
 * Built in pyite/kube's image build: clang -O2 -g -target bpf -c xdp_drop_9999.c -o xdp_drop_9999.o
 * (-g keeps BTF, so `bpftool map dump name xdp_stats` shows the map's types). Attach it with
 *   ip link set dev eth1 xdp obj /opt/pyite/ebpf/xdp_drop_9999.o sec xdp
 */
#include <linux/bpf.h>
#include <linux/if_ether.h>
#include <linux/in.h>
#include <linux/ip.h>
#include <linux/udp.h>
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_endian.h>

#define STAT_PASSED 0
#define STAT_DROPPED 1

/* One counter per CPU: each CPU adds to its own copy, so no locking; a reader sums the copies. */
struct {
	__uint(type, BPF_MAP_TYPE_PERCPU_ARRAY);
	__uint(max_entries, 2);
	__type(key, __u32);
	__type(value, __u64);
} xdp_stats SEC(".maps");

static __always_inline int count(__u32 key, int verdict)
{
	__u64 *n = bpf_map_lookup_elem(&xdp_stats, &key);

	if (n)
		*n += 1;
	return verdict;
}

SEC("xdp")
int xdp_drop_9999(struct xdp_md *ctx)
{
	void *data = (void *)(long)ctx->data;
	void *end = (void *)(long)ctx->data_end;
	struct ethhdr *eth = data;
	struct iphdr *ip;
	struct udphdr *udp;

	/* The verifier refuses any read it can't prove stays inside the packet: check each header's end first. */
	if ((void *)(eth + 1) > end || eth->h_proto != bpf_htons(ETH_P_IP))
		return count(STAT_PASSED, XDP_PASS);
	ip = (void *)(eth + 1);
	if ((void *)(ip + 1) > end || ip->protocol != IPPROTO_UDP || ip->ihl < 5)
		return count(STAT_PASSED, XDP_PASS);
	udp = (void *)ip + ip->ihl * 4; /* the IPv4 header is ihl 32-bit words long (options included) */
	if ((void *)(udp + 1) > end)
		return count(STAT_PASSED, XDP_PASS);
	if (udp->dest == bpf_htons(9999))
		return count(STAT_DROPPED, XDP_DROP);
	return count(STAT_PASSED, XDP_PASS);
}

/* The kernel lets a program call GPL-only helpers only if it declares a GPL-compatible license. */
char LICENSE[] SEC("license") = "Dual MIT/GPL";
