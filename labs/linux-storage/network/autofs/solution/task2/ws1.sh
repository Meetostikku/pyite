echo '/home  /etc/auto.home' > /etc/auto.master.d/home.autofs
echo '*  -rw  nas1:/home/&' > /etc/auto.home
systemctl reload autofs
