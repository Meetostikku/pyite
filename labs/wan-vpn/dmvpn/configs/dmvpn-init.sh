# A DMVPN-style router: one multipoint GRE interface (gre1) with a key and no remote end, FRR's
# NHRP daemon (nhrpd) to learn where each overlay address lives, and strongSwan's charon, which
# nhrpd asks for IPsec over the VICI socket once the lab turns protection on.
ip route del default dev eth0 2>/dev/null
ip -6 route del default dev eth0 2>/dev/null
case "$(hostname)" in
  hub) tun=10.255.0.1 ;; spoke1) tun=10.255.0.2 ;; spoke2) tun=10.255.0.3 ;;
esac
ip link add gre1 type gre key 42 ttl 64 dev eth2 2>/dev/null
ip addr replace $tun/32 dev gre1
ip link set gre1 up
# strongSwan: bypass-lan off (the gateways decide what to protect), a log file, then charon
sed -i 's/^\( *load = \)yes/\1no/' /etc/strongswan.d/charon/bypass-lan.conf
cat > /etc/strongswan.d/pyite-log.conf <<'CONF'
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
# eth0 is containerlab's management network, not part of the lab: keep charon off it, or MOBIKE
# advertises eth0's address and moves the tunnel there when the real path fails (Gitea #131)
cat > /etc/strongswan.d/pyite-mgmt.conf <<'CONF'
charon {
  interfaces_ignore = eth0
}
CONF
pgrep -x charon >/dev/null || (setsid /usr/lib/strongswan/charon >/dev/null 2>&1 &)
for i in 1 2 3 4 5 6 7 8 9 10; do [ -S /var/run/charon.vici ] && break; sleep 0.5; done
# nhrpd itself is started by FRR with the other daemons: labctl turns it on for any router whose
# config has nhrp lines (core.FRR_DAEMONS, #94), and FRR hands it the gre1 stanza from frr.conf
