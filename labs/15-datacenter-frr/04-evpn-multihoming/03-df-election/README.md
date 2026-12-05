# Designated Forwarder (DF) election

## Scenario

`leaf1` and `leaf2` now share Ethernet Segment `00:11:11:11:11:11:11:11:11:01` and have discovered each other through Ethernet Virtual Private Network (EVPN) Route Type 4. They have already elected a **Designated Forwarder (DF)** to send Broadcast, Unknown Unicast, and Multicast (BUM) frames down `bond1` to `h1`, but only by a tie-break: both advertise FRR's default preference. In this lab you make the election deliberate, so `leaf1` wins because you said so.

| Node | Ethernet Segment | DF preference | Expected role (BUM) |
|------|------------------|---------------|---------------------|
| `leaf1` (`10.255.0.11`) | `bond1`, Ethernet Segment Identifier (ESI) `...:01` | `200` | Designated Forwarder (DF) |
| `leaf2` (`10.255.0.12`) | `bond1`, ESI `...:01` | `100` | Non-DF backup |

## Concepts for this lab

In lab 2 `leaf1` and `leaf2` discovered each other on the segment via EVPN Route Type 4 (`dc-reading-evpn-multihoming` covers all multihoming mechanisms). Here you control which leaf forwards BUM traffic down `bond1` using **DF election**.

### Why BUM traffic needs one elected forwarder

When remote server `h2` sends an Address Resolution Protocol (ARP) broadcast, `leaf3` uses ingress replication (Route Type 3) to send one Virtual Extensible LAN (VXLAN) copy to `leaf1` and one copy to `leaf2`. If *both* leaves forwarded that broadcast down to `h1`, `h1` would receive every broadcast and multicast frame twice.

**DF election** (Request for Comments (RFC) 7432 §8.5) prevents duplicates: the leaves on an Ethernet Segment elect **exactly one DF** to forward BUM traffic down the segment, while every **non-DF** drops BUM traffic headed toward it. In all-active mode, both DF and non-DF still forward *unicast* traffic at full speed.

### Modulo, Highest Random Weight (HRW), and preference-based DF election

Three DF election algorithms exist across the EVPN standards, and all candidates on an Ethernet Segment must agree on the same one (RFC 8584 requires a fallback to modulo if peers disagree). Each leaf names its algorithm in the **DF Election extended community** on its Route Type 4.

**Modulo election** (the default in RFC 7432 §8.5 and RFC 8365 §8.1.5) sorts the candidate VXLAN Tunnel Endpoint (VTEP) Internet Protocol (IP) addresses in ascending order (`0..N-1`) and picks index `VNI mod N`. For `VNI 10010` with two leaves, `10010 mod 2 = 0`, so `leaf1` (`10.255.0.11`, index `0`) wins. Modulo needs no configuration, but if a third leaf joins or reboots, `N` changes from `2` to `3`, reshuffling roughly two-thirds of all Virtual LANs (VLANs) at once.

**Highest Random Weight (HRW)** (RFC 8584 §3) computes a hash weight over `(VNI, ESI, VTEP-IP)` and elects the highest, spreading BUM load evenly while moving only the failed leaf's VLANs on a reboot. **Preference-based election** (RFC 9785, updating RFC 8584) gives operators explicit control: each leaf advertises a 16-bit preference in the DF Election extended community. The highest preference wins, with ties broken by the lowest VTEP IP.

**FRR implements preference-based election only.** It is always on, as algorithm `2` (`DF: (alg: 2, pref: 32767)` in the Route Type 4 you saw in lab 2), and every leaf starts at preference `32767`. With equal preferences the tie-break decides, which is why `leaf1` (`10.255.0.11`, the lower address) is already the DF. FRR also elects one DF per Ethernet Segment, for all the segment's VXLAN Network Identifiers (VNIs) together, rather than one per VNI.

To prevent transient duplicates when a segment first comes up, RFC 7432 §8.5 specifies a **DF election wait timer** (`3 seconds` by default): a leaf advertises its Route Type 4 and waits for its peers' routes before electing. When the DF fails and withdraws its Route Type 4, the surviving leaf promotes itself to DF and resumes BUM forwarding to `h1`.

### How the election reaches the data plane

Upstream Linux has no built-in hook for EVPN DF filtering, so PYITE's FRR image applies FRR's decision with Linux traffic control (`tc`), as described in lab 2. VXLAN packets arriving on the uplinks get a mark: `2` if they came from a peer on the same segment, `1` from any other VTEP. Egress filters on `bond1` then drop multicast-destination frames (BUM) that carry:

| Mark | Dropped on | Rule it implements |
|---|---|---|
| `2` (from the ES peer) | both leaves | Split horizon (local bias): the peer already delivered it to `h1` |
| `1` (from another VTEP, e.g. `leaf3`) | the non-DF only | DF filtering: only the DF delivers remote BUM to `h1` |

`tc filter show dev bond1 egress` shows these rules; the non-DF has one more (`pref 3 ... handle 0x1`) than the DF.

### Reading the output in this lab

`show evpn es detail` on `leaf1` and `leaf2`:

| Field | Meaning |
|---|---|
| `ESI` | `00:11:11:11:11:11:11:11:11:01`; must match on both leaves |
| `DF status` | `df` or `non-df`: this leaf's own result |
| `DF preference` | This leaf's own preference |
| `VTEPs` | Each peer on the segment with its `df_alg` and `df_pref`, as learned from its Route Type 4 |

In `show evpn es`, the `N` in the `Type` column marks a non-DF.

## Before you start

- `dc-evpn-multihoming-esi-type-4-type-1-frr`: the Ethernet Segment with Route Type 4 and Route Type 1 signaling.

Look at the election as it stands on `leaf2`:

```on:leaf2
show evpn es detail
```

```text
ESI: 00:11:11:11:11:11:11:11:11:01
 Type: Local,Remote
 Interface: bond1
 State: up
 ...
 DF status: non-df
 DF preference: 32767
 VTEPs:
     10.255.0.11 df_alg: preference df_pref: 32767 nh: 268435458
```

## Why BUM traffic needs one elected forwarder

With preference `200` on `leaf1` and `100` on `leaf2`, `leaf1` wins DF election and forwards BUM copies to `h1`, while `leaf2` drops them:

```mermaid
flowchart TD
  L3["leaf3 (remote)"] -->|"VXLAN ARP copy"| L1["leaf1 (DF · pref 200)"]
  L3 -->|"VXLAN ARP copy"| L2["leaf2 (non-DF · pref 100)"]
  L1 -->|"forwards BUM"| H1["h1 (bond0)"]
  L2 -.->|"drops BUM"| H1
```

**Predict.** With preference `200` on `leaf1` and `100` on `leaf2`, which leaf will forward ARP broadcasts from `h2` down to `h1`, and what will the other leaf do with unicast Internet Control Message Protocol (ICMP) replies? What would change if you gave `leaf2` preference `300` instead?

**Task 1.** Set DF preference `200` on `leaf1`'s `bond1` and `100` on `leaf2`'s `bond1`.

```on:leaf1
configure terminal
interface bond1
 evpn mh es-df-pref 200
exit
end
```

```vendors
eos:
  cmd: |
    interface Port-Channel1
     evpn ethernet-segment
      designated-forwarder election algorithm preference 200
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```on:leaf2
configure terminal
interface bond1
 evpn mh es-df-pref 100
exit
end
```

Inspect the DF election on both leaves:

```on:leaf1
show evpn es detail
```

```text
ESI: 00:11:11:11:11:11:11:11:11:01
 Type: Local,Remote
 Interface: bond1
 State: up
 Bridge port: yes
 Ready for BGP: yes
 VNI Count: 1
 MAC Count: 2
 DF status: df
 DF preference: 200
 Nexthop group: 536870913
 VTEPs:
     10.255.0.12 df_alg: preference df_pref: 100 nh: 268435458
```

```on:leaf2
show evpn es
```

```text
Type: B bypass, L local, R remote, N non-DF
ESI                            Type ES-IF                 VTEPs
00:11:11:11:11:11:11:11:11:01  LRN  bond1                 10.255.0.11
```

The new preferences travel in Route Type 4, so any spine shows them:

```on:spine1
show bgp l2vpn evpn route type es
```

```text
Route Distinguisher: 10.255.0.11:3
 *>  [4]:[00:11:11:11:11:11:11:11:11:01]:[32]:[10.255.0.11]
                    10.255.0.11                   100      0 i
                    ET:8 ES-Import-Rt:11:11:11:11:11:11 DF: (alg: 2, pref: 200)
Route Distinguisher: 10.255.0.12:3
 *>  [4]:[00:11:11:11:11:11:11:11:11:01]:[32]:[10.255.0.12]
                    10.255.0.12                   100      0 i
                    ET:8 ES-Import-Rt:11:11:11:11:11:11 DF: (alg: 2, pref: 100)
```

Finally, the data-plane side on the non-DF:

```bash on:leaf2
tc filter show dev bond1 egress
```

```text
filter protocol all pref 1 flower chain 10 handle 0x1
  dst_mac 01:00:00:00:00:00/01:00:00:00:00:00
	action order 1: gact action drop
filter protocol all pref 2 fw chain 0 handle 0x2
	action order 1: gact action goto chain 10
filter protocol all pref 3 fw chain 0 handle 0x1
	action order 1: gact action goto chain 10
```

Run the same on `leaf1`: it has no `pref 3` rule, so BUM from `leaf3` passes to `h1`.

### What happened

Both leaves advertised the DF Election extended community in their Route Type 4 with algorithm `2` (preference) and values `200` (`leaf1`) and `100` (`leaf2`) (RFC 9785). Both independently elected `leaf1` as DF for the segment and put `leaf2` in non-DF state, so `leaf2`'s `bond1` now drops BUM frames from other VTEPs while still carrying unicast. The outcome is the same DF as before, but it no longer depends on which leaf happens to have the lower address.

<details class="deeper"><summary>Going deeper: DF election in FRR and on other platforms</summary>

FRR advertises and honours only the preference algorithm; there is no modulo or HRW option. SR Linux defaults to modulo and also offers `hrw` and `preference`. In a mixed fabric, every leaf on a segment must use the same algorithm, or RFC 8584 makes them all fall back to modulo, which FRR does not run, so pair FRR segments with peers configured for preference.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-multihoming-df-election-frr
```

## Security lens

- If two multihomed leaves lose EVPN Route Type 4 visibility of each other (a control-plane partition) while both remain connected to `h1`, both elect themselves DF and duplicate every broadcast and multicast frame to `h1`.
- Notice it: `show evpn es detail` on `leaf1` shows `DF status: df` and no peer under `VTEPs`, while `leaf2` also shows `df`.
- Stop it: run two redundant spine route reflectors over Equal-Cost Multi-Path (ECMP) underlay paths, so a single spine failure cannot partition Route Type 4 visibility.

## Further consideration

1. With 500 VLANs on one Ethernet Segment, preference `200` on `leaf1` makes `leaf1` the DF for all 500 VLANs. How does Highest Random Weight (HRW) election spread BUM load 50/50 across `leaf1` and `leaf2` while minimizing disruption on a leaf reboot?
2. How does DF election behave differently in single-active multihoming compared to all-active multihoming?

## Reference

- [RFC 7432 §8.5](https://www.rfc-editor.org/rfc/rfc7432#section-8.5): Designated Forwarder election in EVPN
- [RFC 8365 §8.1.5](https://www.rfc-editor.org/rfc/rfc8365#section-8.1.5): VXLAN modulo (`VNI mod N`) DF election
- [RFC 8584 §3](https://www.rfc-editor.org/rfc/rfc8584#section-3): DF Election extended community framework and Highest Random Weight (HRW)
- [RFC 9785](https://www.rfc-editor.org/rfc/rfc9785): Preference-Based EVPN Designated Forwarder Election
- [FRR 10.4 user guide: EVPN multihoming](https://docs.frrouting.org/en/latest/evpn.html#evpn-multihoming): `evpn mh es-df-pref`
