# Enforce DMARC on mx2: act on the sender's published policy, and stop rejecting on SPF alone
# (SPF fails for every forwarded message; DMARC passes it on an aligned DKIM signature).
rm -f /etc/rspamd/local.d/force_actions.conf
cat > /etc/rspamd/local.d/dmarc.conf <<'CONF'
actions {
  quarantine = "add header";
  reject = "reject";
}
CONF
kill -HUP $(pgrep -f 'rspamd: main')
sleep 3
