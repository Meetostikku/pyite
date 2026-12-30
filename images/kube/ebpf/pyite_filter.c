// SPDX-License-Identifier: (GPL-2.0-only OR MIT)
/* pyite_filter: one port filter, two hooks, for the k8s-ebpf troubleshooting lab (PYITE).
 *
 * The same check runs in two programs: pyite_xdp (section "xdp", on receive, before the sk_buff exists) and
 * pyite_tc (section "tc", the traffic-control hook, on an sk_buff, ingress or egress). Both drop an IPv4 TCP or
 * UDP packet whose (protocol, destination port) is a key of the hash map drop_ports, and pass the rest, counting
 * in the per-CPU array filter_stats (key 0 = passed, key 1 = dropped). drop_ports starts empty; add a port with
 *   bpftool map update name drop_ports key 17 0 0x23 0x29 value 1     # UDP (17), port 9001 (0x2329)
 * (the port in network byte order, high byte first).
 *
 * Built in pyite/kube's image build: clang -O2 -g -target bpf -c pyite_filter.c -o pyite_filter.o
 */
#include <linux/bpf.h>
#include <linux/if_ether.h>
#include <linux/in.h>
#include <linux/ip.h>
#include <linux/pkt_cls.h>
#include <linux/tcp.h>
#include <linux/udp.h>
#include <bpf/bpf_helpers.h>
#include <bpf/bpf_endian.h>

#define STAT_PASSED 0
#define STAT_DROPPED 1

struct port_key {
	__u8 proto;   /* IPPROTO_TCP (6) or IPPROTO_UDP (17) */
	__u8 pad;     /* always 0: keys are compared byte by byte */
	__be16 dport; /* destination port, network byte order */
};

struct {
	__uint(type, BPF_MAP_TYPE_HASH);
	__uint(max_entries, 16);
	__type(key, struct port_key);
	__type(value, __u8);
} drop_ports SEC(".maps");

struct {
	__uint(type, BPF_MAP_TYPE_PERCPU_ARRAY);
	__uint(max_entries, 2);
	__type(key, __u32);
	__type(value, __u64);
} filter_stats SEC(".maps");

/* Returns 1 to drop the packet between data and end, 0 to pass it, and counts the verdict. */
static __always_inline int should_drop(void *data, void *end)
{
	struct ethhdr *eth = data;
	struct iphdr *ip;
	struct port_key key = {};
	__u32 stat = STAT_PASSED;
	__u64 *n;

	if ((void *)(eth + 1) > end || eth->h_proto != bpf_htons(ETH_P_IP))
		goto out;
	ip = (void *)(eth + 1);
	if ((void *)(ip + 1) > end || ip->ihl < 5)
		goto out;
	if (ip->protocol != IPPROTO_TCP && ip->protocol != IPPROTO_UDP)
		goto out;
	{
		/* TCP and UDP both start with the source port, then the destination port, so one header
		 * pointer serves both. It is checked and read through the same variable: barrier_var() keeps
		 * Clang (23.1, #2804) from reading through a copy the verifier hasn't seen checked. */
		struct udphdr *l4 = (void *)ip + ip->ihl * 4;

		barrier_var(l4);
		if ((void *)(l4 + 1) > end)
			goto out;
		key.dport = l4->dest;
	}
	key.proto = ip->protocol;
	if (bpf_map_lookup_elem(&drop_ports, &key))
		stat = STAT_DROPPED;
out:
	n = bpf_map_lookup_elem(&filter_stats, &stat);
	if (n)
		*n += 1;
	return stat == STAT_DROPPED;
}

SEC("xdp")
int pyite_xdp(struct xdp_md *ctx)
{
	return should_drop((void *)(long)ctx->data, (void *)(long)ctx->data_end) ? XDP_DROP : XDP_PASS;
}

SEC("tc")
int pyite_tc(struct __sk_buff *skb)
{
	return should_drop((void *)(long)skb->data, (void *)(long)skb->data_end) ? TC_ACT_SHOT : TC_ACT_OK;
}

char LICENSE[] SEC("license") = "Dual MIT/GPL";
