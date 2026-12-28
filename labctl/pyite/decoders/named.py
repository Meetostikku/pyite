"""Protocols the platform only names, records or counts as control plane, with no decoder of their own.

Each is still one Descriptor: its ports for the live header parser (pktparse.py), its capture clause
for the control-plane ring, and whether flows.classify counts it as control plane. A protocol that
gets a show-card summary or a ladder moves to a module of its own (decoders/__init__.py).
Port and protocol numbers: IANA service names and port numbers, protocol numbers, EtherTypes.
"""
from __future__ import annotations

from ._base import Descriptor

DESCRIPTORS = [
    # L2
    Descriptor(name="stp", title="STP", capture=["stp"], control=["stp"], presets=["STP"]),
    Descriptor(name="lldp", title="LLDP", capture=["ether proto 0x88cc"], control=["lldp"], presets=["LLDP"]),
    Descriptor(name="lacp", title="LACP", capture=["ether proto 0x8809"], control=["lacp"], presets=["LACP"]),
    # IP protocols
    Descriptor(name="igmp", title="IGMP", ip={2: ("igmp", "IGMP")}, capture=["igmp"], control=["igmp"], presets=["IGMP"]),
    Descriptor(name="rsvp", title="RSVP", ip={46: ("rsvp", "RSVP")}, capture=["ip proto 46"], control=["rsvp"],
               presets=["RSVP-TE"]),
    Descriptor(name="esp", title="ESP", ip={50: ("esp", "ESP")}, presets=["ESP"]),
    Descriptor(name="ah", title="AH", ip={51: ("ah", "AH")}),
    Descriptor(name="sctp", title="SCTP", ip={132: ("sctp", "SCTP")}),
    # UDP services
    Descriptor(name="ntp", title="NTP", udp={123: ("ntp", "NTP")}, capture=["udp port 123"], control_ports=["123"],
               presets=["NTP"]),
    Descriptor(name="rip", title="RIP", udp={520: ("rip", "RIPv2")}, presets=["RIP"]),
    Descriptor(name="dhcpv6", title="DHCPv6", udp={546: ("dhcpv6", "DHCPv6"), 547: ("dhcpv6", "DHCPv6")}, presets=["DHCPv6"]),
    Descriptor(name="hsrp", title="HSRP", udp={1985: ("hsrp", "HSRP")}),
    Descriptor(name="radius", title="RADIUS", udp={1812: ("radius", "RADIUS")}, presets=["RADIUS"]),
    Descriptor(name="tftp", title="TFTP", udp={69: ("tftp", "TFTP")}, presets=["TFTP"]),
    # TCP services
    Descriptor(name="ssh", title="SSH", tcp={22: ("ssh", "SSH"), 830: ("ssh", "SSH")}, control_ports=["830"],
               presets=["SSH", "NETCONF"]),
    Descriptor(name="telnet", title="Telnet", tcp={23: ("telnet", "TELNET")}),
    Descriptor(name="http", title="HTTP", tcp={80: ("http", "HTTP")}, presets=["HTTP"]),
    Descriptor(name="pgsql", title="PostgreSQL", tcp={5432: ("pgsql", "PGSQL")}),
    Descriptor(name="msdp", title="MSDP", tcp={639: ("msdp", "MSDP")}, control_ports=["639"], presets=["MSDP"]),
    Descriptor(name="gnmi", title="gNMI", control_ports=["57400"], presets=["gNMI"]),
]
