# SSH by its app profile, from the office LAN only. Deleting by rule (not by number) is safe to run twice.
ufw delete allow 22/tcp
ufw allow from 192.168.10.0/24 to any app OpenSSH
