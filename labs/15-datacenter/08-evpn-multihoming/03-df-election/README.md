# Designated Forwarder (DF) election

## Scenario

`leaf1` and `leaf2` now share Ethernet Segment `es-h1` and have discovered each other through Ethernet Virtual Private Network (EVPN) Route Type 4. By default they use modulo election to decide who forwards Broadcast, Unknown Unicast, and Multicast (BUM) frames down `lag1`, which can shift unpredictably when a leaf reboots. In this lab you switch `es-h1` to deterministic preference-based **Designated Forwarder (DF)** election.

| Node | Ethernet Segment | DF preference | Expected role (BUM) |
|------|------------------|---------------|---------------------|
| `leaf1` (`10.255.0.11`) | `es-h1` | `200` | Designated Forwarder (DF) |
| `leaf2` (`10.255.0.12`) | `es-h1` | `100` | Non-DF backup |

## Concepts for this lab

In lab 2 `leaf1` and `leaf2` discovered each other on `es-h1` via EVPN Route Type 4 (`dc-reading-evpn-multihoming` covers all multihoming mechanisms). Here you control which leaf forwards BUM traffic down `lag1` using **DF election**.

### Why BUM traffic needs one elected forwarder

When remote server `h2` sends an Address Resolution Protocol (ARP) broadcast, `leaf3` uses ingress replication (Route Type 3) to send one Virtual Extensible LAN (VXLAN) copy to `leaf1` and one copy to `leaf2`. If *both* leaves forwarded that broadcast down `lag1`, `h1` would receive every broadcast and multicast frame twice.

**DF election** (Request for Comments (RFC) 7432 §8.5) prevents duplicates: for each Ethernet Segment and Ethernet VPN Instance (EVI), the peering leaves elect **exactly one DF** to forward BUM traffic down `lag1`, while every **non-DF** leaf drops BUM traffic headed toward `lag1`. Crucially, in All-Active mode, both DF and non-DF leaves still forward *unicast* traffic at full speed.

### Modulo, Highest Random Weight (HRW), and Preference-based DF election

Three DF election algorithms exist across the EVPN standards, and all candidates on an Ethernet Segment must agree on the same algorithm (RFC 8584 requires automatic fallback to Modulo if peers disagree).

**Modulo election** (the default in RFC 7432 §8.5 and RFC 8365 §8.1.5) sorts all candidate VXLAN Tunnel Endpoint (VTEP) Internet Protocol (IP) addresses in ascending order (`0..N-1`) and picks index `VNI mod N`. For `VNI 10010` with two leaves (`10.255.0.11` at index `0`, `10.255.0.12` at index `1`), `10010 mod 2 = 0`, so `leaf1` wins. Modulo requires zero configuration, but if a third leaf joins or reboots, `N` changes from `2` to `3`, reshuffling roughly two-thirds of all Virtual LANs (VLANs) at once.

**Highest Random Weight (HRW)** (RFC 8584 §3) solves that churn by computing a deterministic hash weight over `(VNI, ESI, VTEP-IP)` and electing the highest weight—spreading BUM load evenly across leaves while moving only the failed leaf's VLANs during a reboot. **Preference-based election** (RFC 9785, updating RFC 8584) gives operators explicit control: each leaf advertises a 16-bit `preference-value` inside the **DF Election Extended Community** on Route Type 4. The highest preference wins deterministically (`200 > 100` here), with ties broken by lowest VTEP IP.

To prevent transient duplicate broadcasts when a leaf boots up or an Ethernet Segment first activates, RFC 7432 §8.5 specifies a **DF election wait timer** (default `3 seconds`). A newly started leaf advertises its Route Type 4 and waits 3 seconds for all peer Type 4 routes to arrive before running the election; when an active DF later fails and withdraws its Route Type 4, the surviving non-DF leaf (`leaf2`) immediately promotes itself to DF and resumes BUM forwarding to `h1`.

### Reading the `show` output in this lab

In `show system network-instance ethernet-segments detail` on `leaf1` and `leaf2`:

| Field | Meaning |
|---|---|
| `ESI` | `00:11:11:11:11:11:11:11:11:01` — must match on both leaves |
| `Multi-homing` / `Oper Multi-homing` | Configured vs operational redundancy mode (`all-active`) |
| `DF Election` / `Oper DF Election` | Configured vs active algorithm (`preference`; falls back to `default` modulo if peers disagree) |
| `Candidates` | `10.255.0.11 (DF), 10.255.0.12` — lists every VTEP discovered via Route Type 4 and marks the elected `(DF)` |

## Before you start

- `dc-evpn-multihoming-esi-type-4-type-1`: Ethernet Segment `es-h1` with Route Type 4 and Route Type 1 signaling.

## Why BUM traffic needs one elected forwarder

With `preference-value 200` on `leaf1` and `100` on `leaf2`, `leaf1` wins DF election and forwards BUM copies to `h1`, while `leaf2` drops them:

```mermaid
flowchart TD
  L3["leaf3 (remote)"] -->|"VXLAN ARP copy"| L1["leaf1 (DF · pref 200)"]
  L3 -->|"VXLAN ARP copy"| L2["leaf2 (non-DF · pref 100)"]
  L1 -->|"forwards BUM"| H1["h1 (bond0)"]
  L2 -.->|"drops BUM"| H1
```

**Predict.** If you configure preference-based DF election with `preference-value 200` on `leaf1` and `100` on `leaf2`, which leaf will forward ARP broadcasts from `h2` down to `h1`, and what will the other leaf do with unicast Internet Control Message Protocol (ICMP) replies?

**Task 1.** Configure preference-based DF election on `es-h1` with `preference-value 200` on `leaf1` and `preference-value 100` on `leaf2`.

```on:leaf1
enter candidate
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 df-election algorithm type preference
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 df-election algorithm preference-alg preference-value 200
commit now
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
enter candidate
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 df-election algorithm type preference
set / system network-instance protocols evpn ethernet-segments bgp-instance 1 ethernet-segment es-h1 df-election algorithm preference-alg preference-value 100
commit now
```

Inspect the DF election state on `leaf1` and `leaf2`:

```on:leaf1
show system network-instance ethernet-segments detail
```

```text
Name                 : es-h1
ESI                  : 00:11:11:11:11:11:11:11:11:01
Multi-homing         : all-active          Oper Multi-homing : all-active
DF Election          : preference          Oper DF Election  : preference
Network-instances:
    tenant-a
     Candidates : 10.255.0.11 (DF), 10.255.0.12
     Interface : lag1.0
```

```on:leaf2
show system network-instance ethernet-segments detail
```

### What happened

Both leaves advertised the DF Election Extended Community inside their Route Type 4 updates carrying `alg = preference` and values `200` (`leaf1`) vs `100` (`leaf2`) (RFC 9785). Both independently elected `leaf1` (`10.255.0.11`) as DF for EVI `10` and placed `leaf2` in non-DF state for BUM—stopping duplicate broadcasts to `h1` while keeping both links active for unicast.

<details class="deeper"><summary>Going deeper: DF election algorithms in SR Linux</summary>

SR Linux defaults to RFC 7432 / RFC 8365 modulo election and supports RFC 8584 `hrw` (Highest Random Weight) and RFC 9785 `preference`. If two peers accidentally configure *different* DF election algorithms, RFC 8584 requires both sides to fall back to modulo election so they agree rather than electing two DFs.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-multihoming-df-election
```

## Security lens

- If two multihomed leaves lose EVPN Route Type 4 visibility of each other (a control-plane partition) while both remain connected to `h1`, both elect themselves DF and duplicate every broadcast and multicast frame to `h1`.
- Notice it: `show system network-instance ethernet-segments detail` on `leaf1` lists only `10.255.0.11 (DF)` without `10.255.0.12` as a candidate.
- Stop it: run dual redundant spine Route Reflectors over Equal-Cost Multi-Path (ECMP) loopbacks so a single spine failure cannot partition Route Type 4 visibility.

## Further consideration

1. With 500 VLANs on one Ethernet Segment, setting `preference-value 200` on `leaf1` makes `leaf1` the DF for all 500 VLANs. How does Highest Random Weight (HRW) election spread BUM load 50/50 across `leaf1` and `leaf2` while minimizing disruption on a leaf reboot?
2. How does DF election behave differently in Single-Active multihoming compared to All-Active multihoming?

## Reference

- [RFC 7432 §8.5](https://www.rfc-editor.org/rfc/rfc7432#section-8.5): Designated Forwarder election in EVPN
- [RFC 8365 §8.1.5](https://www.rfc-editor.org/rfc/rfc8365#section-8.1.5): VXLAN modulo (`VNI mod N`) DF election
- [RFC 8584 §3](https://www.rfc-editor.org/rfc/rfc8584#section-3): DF Election Extended Community framework and Highest Random Weight (HRW)
- [RFC 9785](https://www.rfc-editor.org/rfc/rfc9785): Preference-Based EVPN Designated Forwarder Election
- [Nokia SR Linux 25.10 EVPN Multihoming Guide](https://documentation.nokia.com/srlinux/): `df-election` configuration
