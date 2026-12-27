# Ticket 4: inbox-index's profile allows the inbox but not the log file the script now appends to. Add that one
# rule (w: AppArmor's append-only a doesn't let the script create the file), reload the profile into this node's
# namespace, and run the job again. The profile stays in enforce mode.
f=/etc/apparmor.d/usr.local.bin.inbox-index
grep -q '/var/log/inbox-index.log' "$f" || sed -i 's#^  /srv/inbox/\*\* rw,$#&\n  /var/log/inbox-index.log w,#' "$f"
apparmor_parser -r "$f"
systemctl start inbox-index.service
