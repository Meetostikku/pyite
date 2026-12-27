# Task 1: authorise ctrl's key for netops, and make sshd listen on the automation LAN too.
mkdir -p /home/netops/.ssh
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKSdruR2VEcFdxBmOeNoTFh7Kokr+fM7Crcp1TYRdcdn netops@ctrl' > /home/netops/.ssh/authorized_keys
chown -R netops:netops /home/netops/.ssh; chmod 700 /home/netops/.ssh; chmod 600 /home/netops/.ssh/authorized_keys
grep -q '^ListenAddress 192.168.1.1' /etc/ssh/sshd_config || sed -i '1a ListenAddress 192.168.1.1' /etc/ssh/sshd_config
kill -HUP "$(cat /run/sshd.pid)"
