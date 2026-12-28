#!/bin/sh
# sw1: an access switch built from a Linux bridge that knows VLANs (vlan_filtering).
#   eth1: the trunk to r1, carrying the data VLAN 10 and the voice VLAN 100, both tagged
#   eth2: alice's desk, where the phone plugs in (and the PC behind it): data VLAN 10 untagged
ip link add br0 type bridge vlan_filtering 1 stp_state 0 2>/dev/null
for p in eth1 eth2; do ip link set "$p" master br0; ip link set "$p" up; bridge vlan del dev "$p" vid 1; done
bridge vlan del dev br0 vid 1 self
bridge vlan add dev eth1 vid 10
bridge vlan add dev eth1 vid 100
bridge vlan add dev eth2 vid 10 pvid untagged
ip link set br0 up
# LLDP with the LLDP-MED extension, as a network connectivity device (class 4), on eth1 and eth2 only.
# -i: no inventory TLVs, which would announce the lab computer's own maker and serial number. The
# image starts its own lldpd at boot; this waits for it, then replaces it.
setsid sh -c 'for i in $(seq 1 30); do pgrep lldpd >/dev/null && break; sleep 1; done; sleep 1
  pkill lldpd; for i in $(seq 50); do pgrep -x lldpd >/dev/null || break; sleep 0.2; done; lldpd -i -M 4 -I eth1,eth2' </dev/null >/dev/null 2>&1 &
