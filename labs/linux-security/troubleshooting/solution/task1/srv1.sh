# Ticket 1: sshd refuses carol's key because her home folder is writable by the team group, so anyone in
# team could replace her authorized_keys (StrictModes). Close the folder again, and give the team a shared
# folder of its own instead (setgid, so files there stay in group team).
chmod 755 /home/carol
install -d -o root -g team -m 2775 /srv/team
