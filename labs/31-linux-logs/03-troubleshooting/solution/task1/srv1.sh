sed -i 's/^debug=yes$/debug=no/' /etc/webapp/webapp.conf
systemctl restart webapp.service
sleep 1
