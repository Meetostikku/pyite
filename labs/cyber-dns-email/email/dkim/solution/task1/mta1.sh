# A 2048-bit RSA key pair for selector s2026, readable by rspamd only, and rspamd told to sign
# pyite.lab's mail with it.
mkdir -p /var/lib/rspamd/dkim
[ -s /var/lib/rspamd/dkim/pyite.lab.s2026.key ] ||
  rspamadm dkim_keygen -d pyite.lab -s s2026 -b 2048 -k /var/lib/rspamd/dkim/pyite.lab.s2026.key > /root/s2026.txt
chown rspamd:rspamd /var/lib/rspamd/dkim/pyite.lab.s2026.key
chmod 600 /var/lib/rspamd/dkim/pyite.lab.s2026.key
cat > /etc/rspamd/local.d/dkim_signing.conf <<'CONF'
domain {
  pyite.lab {
    selector = "s2026";
    path = "/var/lib/rspamd/dkim/pyite.lab.s2026.key";
  }
}
CONF
kill -HUP $(pgrep -f 'rspamd: main')
sleep 3
