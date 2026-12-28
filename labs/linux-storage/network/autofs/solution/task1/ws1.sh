echo '/nas  /etc/auto.nas  --timeout=60' > /etc/auto.master.d/nas.autofs
printf 'projects  -rw  nas1:/projects\narchive   -ro  nas1:/archive\n' > /etc/auto.nas
systemctl enable --now autofs
