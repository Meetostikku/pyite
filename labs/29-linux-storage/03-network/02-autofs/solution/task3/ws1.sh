sed -i 's/--timeout=[0-9]*/--timeout=30/' /etc/auto.master.d/nas.autofs
systemctl restart autofs
