# A VPN gateway: FRR routes, strongSwan's charon daemon speaks IKEv2, and the kernel's XFRM
# framework encrypts. charon starts with no connections; the labs add them in
# /etc/swanctl/conf.d/ and load them with `swanctl --load-all`.
ip route del default dev eth0 2>/dev/null
ip -6 route del default dev eth0 2>/dev/null
# home's LAN is a dummy interface (no host behind it)
[ "$(hostname)" = home ] && { ip link add lan0 type dummy 2>/dev/null; ip link set lan0 up; }
# bypass-lan would exempt every directly connected subnet from IPsec; these gateways decide for
# themselves, so it stays off.
sed -i 's/^\( *load = \)yes/\1no/' /etc/strongswan.d/charon/bypass-lan.conf
# eth0 is containerlab's management network, not part of the lab: keep charon off it, or MOBIKE
# advertises eth0's address and moves the tunnel there when the real path fails (Gitea #131)
cat > /etc/strongswan.d/pyite-mgmt.conf <<'CONF'
charon {
  interfaces_ignore = eth0
}
CONF
cat > /etc/strongswan.d/pyite-log.conf <<'CONF'
# charon's log: IKE and configuration events at level 1, with timestamps
charon {
  filelog {
    charon {
      path = /var/log/charon.log
      time_format = %b %e %T
      flush_line = yes
      default = 1
      ike = 1
      cfg = 1
    }
  }
}
CONF
pgrep -x charon >/dev/null || (setsid /usr/lib/strongswan/charon >/dev/null 2>&1 &)
for i in 1 2 3 4 5 6 7 8 9 10; do [ -S /var/run/charon.vici ] && break; sleep 0.5; done
