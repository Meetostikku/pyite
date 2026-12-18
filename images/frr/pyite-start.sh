#!/bin/sh
# A lab whose topology is a committed <lab>.clab.yml (docs/proposals/vscode-containerlab.md) binds its
# start config read-only at /etc/pyite/start.conf, so any containerlab tool can deploy it and a
# "write memory" in the router can't change the lab's file (#41). Copy it into place once per container;
# a restarted container keeps what was saved. Labs rendered by labctl bind /etc/frr/frr.conf directly
# and skip this.
if [ -f /etc/pyite/start.conf ] && [ ! -e /etc/frr/.pyite-start-copied ]; then
  cp /etc/pyite/start.conf /etc/frr/frr.conf
  chown frr:frr /etc/frr/frr.conf 2>/dev/null || true
  touch /etc/frr/.pyite-start-copied
fi
# PYITE_FRR_DAEMONS="bgpd ospfd ...": the daemons this node runs besides zebra, mgmtd and watchfrr (#61),
# set per node in the committed topology. Unset: /etc/frr/daemons as it is (bound by labctl, or the image's).
if [ -n "${PYITE_FRR_DAEMONS:-}" ] && [ -f /usr/lib/frr/pyite-daemons.base ]; then
  cp /usr/lib/frr/pyite-daemons.base /etc/frr/daemons
  # shellcheck disable=SC2013  # daemon names are single words
  for d in $(sed -nE 's/^([a-z0-9]*d)=(yes|no)$/\1/p' /etc/frr/daemons); do
    case " $PYITE_FRR_DAEMONS " in
      *" $d "*) sed -i "s/^$d=no$/$d=yes/" /etc/frr/daemons ;;
      *) sed -i "s/^$d=yes$/$d=no/" /etc/frr/daemons ;;
    esac
  done
fi
# Start lldpd alongside FRR. Hostname is advertised as the LLDP system name.
lldpd -I '*,!eth0,!lo' -M 4 >/dev/null 2>&1 || true
/usr/lib/frr/pyite-evpn-mh.sh >/dev/null 2>&1 &   # EVPN multihoming data-plane gaps (idle without VXLAN)
exec /usr/lib/frr/docker-start
