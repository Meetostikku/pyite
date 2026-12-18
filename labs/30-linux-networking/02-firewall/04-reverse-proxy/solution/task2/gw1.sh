# el1 joins the group; the zone shares the round-robin turn between nginx's worker processes
grep -q 'server 192.168.10.11:80;' /etc/nginx/sites-available/office || \
  sed -i 's/^    server 192.168.10.10:80;$/    zone office_web 64k;\n    server 192.168.10.10:80;\n    server 192.168.10.11:80;/' /etc/nginx/sites-available/office
nginx -t && systemctl reload nginx.service
