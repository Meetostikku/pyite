printf '# Helpdesk: reset any user'"'"'s password, never root'"'"'s.\n%%helpdesk ALL=(root) /usr/bin/passwd [A-Za-z]*, !/usr/bin/passwd *root*\n' > /etc/sudoers.d/helpdesk.new
chmod 440 /etc/sudoers.d/helpdesk.new
visudo -cqf /etc/sudoers.d/helpdesk.new && mv /etc/sudoers.d/helpdesk.new /etc/sudoers.d/helpdesk
