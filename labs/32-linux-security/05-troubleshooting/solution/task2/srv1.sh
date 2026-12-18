# Ticket 2: the office policy lets in only members of sshusers (AllowGroups), and bob was never added.
usermod -aG sshusers bob
