// SPDX-License-Identifier: (GPL-2.0-only OR MIT)
/* xdp_bad: an XDP program the kernel's verifier REJECTS, on purpose, for the k8s-ebpf labs (PYITE).
 *
 * It is a counter like xdp_drop_9999's with one line missing: the NULL check after bpf_map_lookup_elem(). The
 * helper returns a pointer to the map value, or NULL when the key isn't in the map, so the verifier types its result
 * "map_value_or_null" and refuses any read or write through it until the program has compared it with NULL.
 * The compiler accepts the program (it is valid C); only loading it fails, and nothing is attached:
 *   ip link set dev eth1 xdp obj /opt/pyite/ebpf/xdp_bad.o sec xdp
 *   bpftool prog load /opt/pyite/ebpf/xdp_bad.o /sys/fs/bpf/xdp_bad
 * Expected verifier log (the last lines; register numbers and instruction offsets can differ by compiler):
 *   R0 invalid mem access 'map_value_or_null'
 *   processed N insns ...
 * and the load returns -EACCES ("Permission denied"). The fix is xdp_drop_9999.c's `if (n)`.
 *
 * Built in pyite/kube's image build: clang -O2 -g -target bpf -c xdp_bad.c -o xdp_bad.o
 */
#include <linux/bpf.h>
#include <bpf/bpf_helpers.h>

/* A hash map, not an array: newer kernels' verifiers prove an array lookup with a constant, in-range key non-NULL
 * by themselves (array slots always exist; the 2025 bpf-next series "Support eliding map lookup nullness", array
 * and per-CPU array maps only) and would accept this program. A hash map's key may be missing, so its lookup stays
 * "map_value_or_null" on every kernel. */
struct {
	__uint(type, BPF_MAP_TYPE_PERCPU_HASH);
	__uint(max_entries, 16);
	__type(key, __u32);
	__type(value, __u64);
} xdp_bad_stats SEC(".maps");

SEC("xdp")
int xdp_bad(struct xdp_md *ctx)
{
	__u32 key = 0;
	__u64 *n = bpf_map_lookup_elem(&xdp_bad_stats, &key);

	*n += 1; /* the bug: n may be NULL here, and the verifier can't prove it isn't */
	return XDP_PASS;
}

char LICENSE[] SEC("license") = "Dual MIT/GPL";
