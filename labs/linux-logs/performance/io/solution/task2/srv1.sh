sed -i 's/^interval=.*/interval=300/' /etc/reportd.conf
systemctl restart reportd
sleep 1
