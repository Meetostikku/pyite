# tell sla-steer about the two paths and the voice class, then start it
cat > /etc/sla-steer.conf <<'CONF'
path wgm 10.200.1.1
path wgi 10.200.2.1
class voice 100 wgm wgi 100 5
CONF
pgrep -f "bin/[s]la-steer" >/dev/null || (setsid /usr/local/bin/sla-steer </dev/null >/dev/null 2>&1 &)
