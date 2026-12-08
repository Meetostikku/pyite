# hq: dead peer detection. After 5 s of silence from branch, hq sends an empty INFORMATIONAL
# request; if retransmissions go unanswered the peer is dead, and dpd_action = restart brings
# the tunnel back as soon as branch answers again. The retransmission schedule (2 s, then x1.8,
# 3 tries) sets how long "unanswered" is: about 24 s instead of the default 165 s.
cat > /etc/strongswan.d/pyite-dpd.conf <<'CONF'
charon {
  retransmit_timeout = 2
  retransmit_base = 1.8
  retransmit_tries = 3
}
CONF
swanctl --reload-settings
grep -q 'dpd_delay' /etc/swanctl/conf.d/branch-vti.conf || \
  sed -i 's/^\(    if_id_out = 42\)$/\1\n    dpd_delay = 5s/' /etc/swanctl/conf.d/branch-vti.conf
# keyingtries = 0: if the restart fails too (the path is still down), keep trying, forever
grep -q 'keyingtries' /etc/swanctl/conf.d/branch-vti.conf || \
  sed -i 's/^\(    dpd_delay = 5s\)$/\1\n    keyingtries = 0/' /etc/swanctl/conf.d/branch-vti.conf
grep -q 'dpd_action' /etc/swanctl/conf.d/branch-vti.conf || \
  sed -i 's/^\(        start_action = start\)$/\1\n        dpd_action = restart/' /etc/swanctl/conf.d/branch-vti.conf
swanctl --load-conns
