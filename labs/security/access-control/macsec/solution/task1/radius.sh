# Turn alice's account back on (the previous lab disabled it), so pc1 can log in again (Gitea #140)
cat > /etc/raddb/mods-config/files/authorize <<'CONF'
alice Cleartext-Password := "alice-lab-pass"
bob Cleartext-Password := "bob-lab-pass"
      Tunnel-Type = VLAN, Tunnel-Medium-Type = IEEE-802, Tunnel-Private-Group-Id = "20"
CONF
pkill -x radiusd; for i in $(seq 50); do pgrep -x radiusd >/dev/null || break; sleep 0.2; done
radiusd -l /var/log/radius/radius.log
