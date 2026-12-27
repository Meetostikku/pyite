#!/bin/sh
# Interface indexes below 65536, so pim6d can route IPv6 multicast (Gitea #555). The kernel's MRT6_ADD_MIF
# takes the interface index in a 16-bit field (struct mif6ctl's mif6c_pifi), so pim6d can't add an
# interface whose index is 65536 or more: MRT6_ADD_MIF fails with "Address not available", the interface
# is missing from /proc/net/ip6_mr_vif, and no IPv6 group is forwarded through it. IPv4 (struct vifctl)
# takes a full int and is not hit. containerlab makes every veth in the VM's own namespace, whose index
# only grows, so once a VM has made some 65,000 interfaces (a day or two of labs) every new link is
# numbered above 65535 and keeps that number inside the lab node.
#
# Bind-mounted from the repo and run on every FRR node (the frr kind in images.yaml), in two parts:
#   pyite-ifindex.sh        the first exec, once containerlab has attached the links: give each data
#                           interface numbered above 65535 a free low index, then leave a mark
#   pyite-ifindex.sh start  the container's command: wait for that mark, then start FRR as the image does
# A device keeps its index when it moves to another namespace unless the index is taken there. So each
# one moves out to a scratch namespace, a dummy holds its old index, and it moves back with a new one.
# Its addresses and per-interface sysctls don't survive the move: that is why FRR waits, and why this
# runs before pyite-links.sh.
MARK=/run/pyite-ifindex.done

if [ "$1" = start ]; then
  n=0
  while [ ! -e $MARK ] && [ $n -lt 60 ]; do sleep 1; n=$((n + 1)); done
  exec /usr/lib/frr/pyite-start.sh
fi

ns=pyite-ifindex
for d in /sys/class/net/*/; do
  i=$(basename "$d")
  case "$i" in lo|eth0) continue;; esac
  idx=$(cat "$d/ifindex" 2>/dev/null) || continue
  [ "$idx" -gt 65535 ] || continue
  [ -e /run/netns/$ns ] || ip netns add $ns || break
  ip link set "$i" netns $ns || continue
  ip link add pyite-ifhold index "$idx" type dummy
  ip -n $ns link set "$i" netns 1      # back into this node's namespace (PID 1's), renumbered
  ip link del pyite-ifhold 2>/dev/null
  # never leave it behind: deleting the scratch namespace would delete the veth with it
  ip -n $ns link show "$i" >/dev/null 2>&1 && ip -n $ns link set "$i" netns 1
  ip link set "$i" up
done
[ -e /run/netns/$ns ] && ip netns del $ns
touch $MARK
exit 0
