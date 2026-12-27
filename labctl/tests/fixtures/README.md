# Test fixtures

Real router output, recorded from a running lab so unit tests can replay it without one.

| Folder / file | Recorded from | Command |
|---|---|---|
| `peers/frr_ospf_neighbor.json` | ospf-adjacencies-02-dr-bdr, r2 (FRR) | `vtysh -c "show ip ospf neighbor json"` |
| `peers/frr_ip_addr.json` | same, r2 | `ip -j -4 addr` |
| `peers/frr_bgp_summary_empty.json` | same, r2 (no BGP) | `vtysh -c "show bgp summary json"` |
| `peers/frr_bgp_summary_ebgp.json` | **hand-written** in FRR's format: one eBGP and one iBGP peer | replace with a recording from a BGP lab |
| `peers/srl_ospf_neighbors.txt` | same lab, r1 (SR Linux) | `sr_cli -d "info from state network-instance * protocols ospf instance * area * interface * neighbor *"` |
| `peers/srl_ipv4_addresses.txt` | same, r1 | `sr_cli -d "info from state interface * subinterface * ipv4 address *"` |
| `peers/frr_isis_neighbor.json` | mpls-isis-rlfa, r1 (FRR) | `vtysh -c "show isis neighbor json"` |
| `peers/frr_ldp_neighbor.json` | same, r1: two link sessions and one targeted (remote LFA) to r4 | `vtysh -c "show mpls ldp neighbor json"` |
| `peers/frr_ospf6_neighbor.json` | ospf-ospfv3-link-local-frr, r2, solution applied | `vtysh -c "show ipv6 ospf6 neighbor json"` |
| `peers/frr_bfd_peers.json` | ai-fabric-failover, leaf1, solutions applied | `vtysh -c "show bfd peers json"` |
| `peers/frr_bgp_summary_unnumbered.json` | same, leaf1 (BGP unnumbered) | `vtysh -c "show bgp summary json"` |
| `peers/frr_msdp_peer.json` | mcast-troubleshooting, r2 | `vtysh -c "show ip msdp peer json"` |
| `peers/srl_batch_isis_bfd.txt` | isis-operations-convergence-bfd-for-isis, r1 (SR Linux) | peers._srl_cmds with isis and bfd, piped to `sr_cli -d` |
| `peers/srl_batch_lacp.txt` | switching-lacp-lldp-lag, sw1, solution applied | peers._srl_cmds with lacp, piped to `sr_cli -d` |
| `peers/srl_batch_lacp_one_partner_gone.txt` | same, after `ip link set eth2 nomaster` on sw2 | same |
| `peers/linux_bond_slaves_no_partner.json` | switching-lacp-lldp-lag-frr, sw2, before sw1's bond existed | `ip -d -j link show type bond_slave` |
| `peers/linux_bond_slaves_bundled.json` | same, sw2, after sw1's bond came up | same |
| `routing/ospf_router.json`, `routing/ospf_network.json` | ospf-lsdb-spf-ecmp-frr, r1, solved | `vtysh -c "show ip ospf database router json"`, `... network json` |
| `routing/ospf_routes_r1.json` | same, r1 | `vtysh -c "show ip route ospf json"` |
| `routing/ospf_addrs.json` | same, every router: `{node: {ip: interface}}` | `ip -j -4 addr`, reduced to that map |
| `routing/isis_db.json`, `routing/isis_hostname.txt` | isis-broadcast-dis-lan-dis-pseudonode-frr, r1, solved | `vtysh -c "show isis database detail json"`, `vtysh -c "show isis hostname"` |
| `routing/isis_neighbor_detail_r1.json`, `routing/isis_routes_r1.json` | same, r1 | `vtysh -c "show isis neighbor detail json"`, `vtysh -c "show ip route isis json"` |
| `routing/isis_cut_db.json`, `routing/isis_cut_neighbor_detail_r1.json`, `routing/isis_cut_interface_detail_r1.json` | same lab, r1, 8 s after cutting `r3:eth1--sw1:eth3` (r3.02 purged, r1 DIS on the cable) | `vtysh -c "show isis database detail json"`, `... neighbor detail json`, `vtysh -c "show isis interface detail json"` |
| `routing/bgp_<node>_<prefix>.json` | bgp-best-path-decision-localpref-frr, solved, one per node and prefix | `vtysh -c "show bgp ipv4 unicast <prefix>/24 json"` |
| `routing/bgp_edge1_config.txt` | same, edge1: the `router bgp` section | `vtysh -c "show running-config"`, cut to that section with sed |

Record a new one with `limactl shell pyite -- sudo -n docker exec nf-<series>-<node> <command> > <file>`
and add a row here. Never edit a recorded file by hand; record it again.
| `pdu-tshark-ek.jsonl` | mpls-isis-rlfa r1 eth1 (IS-IS, LDP, LLDP, ARP); ospf-adjacencies-hellos r2 eth1 while `labctl solve` fixed the timers (OSPF Hello → Full); bgp-ebgp-fundamentals-fsm-session-frr r1 eth1 while the session came up, r2 advertised then withdrew 203.0.113.0/24 and r1 cleared it (TCP, BGP, ICMP, ARP) | `tshark -T ek` with `-e` for every field in `pdu.FIELDS` (`pdu.argv`); the `layers` object of one packet per line, one of each kind |
| `decoders/` | throwaway containers on a private network in the VM (its README.md): SNMP v1/v2c/v3 and traps, syslog RFC 3164/5424 over UDP and TCP, NetFlow v5/v9 and IPFIX, LDAP, Kerberos over UDP and TCP | the pcaps, and per pcap the tshark rows the ladder or stream reads and the `-T ek` lines pdu.py reads (`decoders/regen.py` rebuilds them) |
| `radios-lab/` | **hand-written** fixture lab for `labctl/tests/vm_radios_check.py` (simulated Wi-Fi radios, ADR-0018); not recorded output | run in the VM: `sudo python3 labctl/tests/vm_radios_check.py` |
| `cloudsync/snapshot.json` | moto 5.2.7 with the #1518 patches (server mode), boto3 1.45.8, seeded like platform-cloud-troubleshooting's two VPCs plus a transit gateway and a site-to-site VPN | `cloudsync.aws.snapshot()` |
| `cloudsync/map.yaml` | **hand-written**: the lab map that goes with that snapshot | (images/auto/cloudsync/cloudsync/lab.py) |
