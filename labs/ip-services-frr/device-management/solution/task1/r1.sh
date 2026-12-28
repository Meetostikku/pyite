# Task 1: alex, with a key and no password, and sshd listening on the engineers' LAN.
id alex >/dev/null 2>&1 || { adduser -D -s /usr/bin/vtysh alex; addgroup alex frrvty; addgroup alex frr; }
mkdir -p /home/alex/.ssh
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEXZkw2sSNrOdfetMQNtJuV9hFkiebp490rF+9nkkc0C alex@admin' > /home/alex/.ssh/authorized_keys
chown -R alex:alex /home/alex/.ssh; chmod 700 /home/alex/.ssh; chmod 600 /home/alex/.ssh/authorized_keys
grep -q '^ListenAddress 192.168.1.1' /etc/ssh/sshd_config || sed -i '1a ListenAddress 192.168.1.1' /etc/ssh/sshd_config
kill -HUP "$(cat /run/sshd.pid)"
