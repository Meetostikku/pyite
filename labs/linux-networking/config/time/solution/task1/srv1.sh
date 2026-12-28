sed -i 's/^pool /#pool /' /etc/chrony/chrony.conf
printf 'server 192.168.2.10 iburst\n' > /etc/chrony/sources.d/ns1.sources
systemctl enable --now chrony.service
chronyc reload sources >/dev/null
