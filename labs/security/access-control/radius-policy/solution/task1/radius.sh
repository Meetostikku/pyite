# Disable alice: reject her whatever she sends, and tell the switch why
cat > /etc/raddb/mods-config/files/authorize <<'CONF'
alice Auth-Type := Reject
      Reply-Message = "alice: account disabled"
bob Cleartext-Password := "bob-lab-pass"
      Tunnel-Type = VLAN, Tunnel-Medium-Type = IEEE-802, Tunnel-Private-Group-Id = "20"
CONF
pkill -x radiusd; for i in $(seq 50); do pgrep -x radiusd >/dev/null || break; sleep 0.2; done
radiusd -l /var/log/radius/radius.log
