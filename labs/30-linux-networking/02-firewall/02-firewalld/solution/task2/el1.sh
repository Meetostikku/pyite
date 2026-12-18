firewall-cmd --permanent --zone=internal --add-source=192.168.10.20/32
firewall-cmd --permanent --zone=internal --add-service=http
firewall-cmd --permanent --zone=public --remove-service=ssh
firewall-cmd --reload
