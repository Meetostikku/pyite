# Ticket 2
cd /root/ans
ansible srv1 -b -m ansible.builtin.systemd_service -a "name=nginx state=reloaded"
