grep -v -E '^10\.40\.0\.11[12][[:space:]]' /etc/hosts > /tmp/hosts.new && cat /tmp/hosts.new > /etc/hosts
net cache flush >/dev/null 2>&1
net ads testjoin >/dev/null 2>&1 || echo 'Harbor-Admin-2026' | net ads join -U administrator >/dev/null 2>&1
systemctl enable --now winbind smbd >/dev/null 2>&1; systemctl restart winbind
for i in $(seq 40); do getent passwd 'HARBOR\alice' >/dev/null 2>&1 && break; sleep 3; done
