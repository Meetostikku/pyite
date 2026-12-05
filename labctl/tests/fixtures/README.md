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

Record a new one with `limactl shell pyite -- sudo -n docker exec nf-<series>-<node> <command> > <file>`
and add a row here. Never edit a recorded file by hand; record it again.
