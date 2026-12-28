#!/usr/bin/env bash
# lab: a bare pyite/kube node (k3s not started) on the lab LAN: the traffic source for the eBPF labs, with
# its own bpftool, pwru and bpftrace, and its own BPF file system.
set -euo pipefail
ip link set eth1 mtu 1500 up
ip addr replace 192.168.10.20/24 dev eth1
# The bpftrace scripts of ebpf-observe-bpftrace, in /root/bt (a node's start file is its only bind)
mkdir -p /root/bt
cat >/root/bt/drops.bt <<'PYITE_BT'
#!/usr/bin/env bpftrace
// drops.bt: count every packet the kernel frees as dropped, by the reason it recorded, for 10 seconds.
// The skb:kfree_skb tracepoint fires when a packet is dropped; its "reason" field is the drop reason
// (include/net/dropreason-core.h).
tracepoint:skb:kfree_skb
{
	@drops[args->reason] = count();
}

interval:s:10
{
	exit();
}
PYITE_BT
cat >/root/bt/retrans.bt <<'PYITE_BT'
#!/usr/bin/env bpftrace
// retrans.bt: count TCP retransmissions this host sends, by destination address and port, for 10 seconds.
// The tcp:tcp_retransmit_skb tracepoint fires each time TCP sends a segment again.
tracepoint:tcp:tcp_retransmit_skb
{
	@retrans[ntop(args->daddr), args->dport] = count();
}

interval:s:10
{
	exit();
}
PYITE_BT
cat >/root/bt/sendmsg_lat.bt <<'PYITE_BT'
#!/usr/bin/env bpftrace
// sendmsg_lat.bt: how long each call to the kernel function tcp_sendmsg takes, in microseconds, as a
// power-of-two histogram, for 10 seconds. The kprobe notes the time an iperf3 thread enters the function,
// keyed by the thread's task (curtask); the kretprobe, when it returns, adds the difference to the histogram.
// The filter keeps other programs on the same kernel out of the histogram.
kprobe:tcp_sendmsg
/comm == "iperf3"/
{
	@start[(uint64)curtask] = nsecs;
}

kretprobe:tcp_sendmsg
/@start[(uint64)curtask]/
{
	@usecs = hist((uint64)(nsecs - @start[(uint64)curtask]) / 1000);
	delete(@start, (uint64)curtask);
}

interval:s:10
{
	clear(@start);
	exit();
}
PYITE_BT
mkdir -p /root/ebpf
mountpoint -q /sys/fs/bpf || mount -t bpf bpf /sys/fs/bpf
mountpoint -q /sys/kernel/tracing || mount -t tracefs tracefs /sys/kernel/tracing 2>/dev/null || true
mountpoint -q /sys/kernel/debug || mount -t debugfs debugfs /sys/kernel/debug 2>/dev/null || true
