# branch: the same probe interval and retransmission schedule; when hq goes silent, branch clears
# its side and waits for hq to come back (hq is the one that restarts the tunnel).
cat > /etc/strongswan.d/pyite-dpd.conf <<'CONF'
charon {
  retransmit_timeout = 2
  retransmit_base = 1.8
  retransmit_tries = 3
}
CONF
swanctl --reload-settings
grep -q 'dpd_delay' /etc/swanctl/conf.d/hq-vti.conf || \
  sed -i 's/^\(    if_id_out = 42\)$/\1\n    dpd_delay = 5s/' /etc/swanctl/conf.d/hq-vti.conf
grep -q 'dpd_action' /etc/swanctl/conf.d/hq-vti.conf || \
  sed -i 's/^\(        start_action = start\)$/\1\n        dpd_action = clear/' /etc/swanctl/conf.d/hq-vti.conf
swanctl --load-conns
