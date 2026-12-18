# Task 3: RADIUS first, local only if RADIUS doesn't answer; bob is a viewer; accounting to noc.
echo '192.168.2.10 lab-radius-secret 3' > /etc/pam_radius_auth.conf; chmod 600 /etc/pam_radius_auth.conf
id bob >/dev/null 2>&1 || { adduser -D -s /usr/local/bin/vtysh-viewer bob; addgroup bob frrvty; }
cat > /etc/pam.d/sshd <<'PAM'
# RADIUS decides when it answers: accept is final, reject is final (die). Only when it doesn't
# answer at all (authinfo_unavail) does the local password get a turn.
auth     [success=done authinfo_unavail=ignore default=die]  pam_radius_auth.so
auth     required  pam_unix.so
account  required  pam_unix.so
session  required  pam_unix.so
session  optional  pam_radius_auth.so
PAM
