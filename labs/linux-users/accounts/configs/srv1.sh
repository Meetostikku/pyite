# srv1: the office server. The accounts, groups and sudo rules the four labs of this series work on.
mkdir -p /root/answers

# the office staff (UIDs 1000-1003 in this order), with lab passwords
id alice >/dev/null 2>&1 || useradd -m -s /bin/bash -c "Alice Ng" alice
id bob   >/dev/null 2>&1 || useradd -m -s /bin/bash -c "Bob Okafor" bob
id erin  >/dev/null 2>&1 || useradd -m -s /bin/bash -c "Erin Walsh" erin
id dave  >/dev/null 2>&1 || useradd -m -s /bin/bash -c "Dave Lin" dave
printf 'alice:Alice-2026\nbob:Bob-2026\nerin:Erin-2026\ndave:Dave-2026\n' | chpasswd
printf 'notes for the handover\n' > /home/erin/handover.txt
chown erin:erin /home/erin/handover.txt
getent group projects >/dev/null || groupadd projects
usermod -aG projects alice

# lab 1: a second account with user number 0, hidden among the others; and the office's /etc/skel
grep -q '^toor:' /etc/passwd || useradd -o -u 0 -g 0 -M -d /root -s /bin/bash toor 2>/dev/null
printf 'Welcome to the office server.\nShared folders are under /srv. Ask IT before installing software.\n' > /etc/skel/README.office

# lab 3: the finance team's folder, before the finance group exists
mkdir -p /srv/finance
chmod 770 /srv/finance

# lab 4: the helpdesk group, a backup script, and a sudo rule a colleague left in a file sudo never reads
getent group helpdesk >/dev/null || groupadd helpdesk
usermod -aG helpdesk dave
cat > /usr/local/sbin/office-backup <<'EOS'
#!/bin/sh
# office-backup: copies /srv into /var/backups/office.tar.gz. Must run as root to read every folder.
tar -czf /var/backups/office.tar.gz -C / srv 2>/dev/null && echo "backup written: /var/backups/office.tar.gz"
EOS
chmod 755 /usr/local/sbin/office-backup
printf '# Alice runs the nightly backup by hand when the office closes.\nalice ALL=(root) NOPASSWD: /usr/local/sbin/office-backup\n' > /etc/sudoers.d/backup.conf
chmod 440 /etc/sudoers.d/backup.conf
true
