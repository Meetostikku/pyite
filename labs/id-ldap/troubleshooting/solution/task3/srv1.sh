# SSSD fetches changed rules at its next smart refresh, every 60 s here (ldap_sudo_smart_refresh_interval)
for i in $(seq 120); do sudo -l -U carol /usr/bin/systemctl restart nginx >/dev/null 2>&1 && break; sleep 1; done
