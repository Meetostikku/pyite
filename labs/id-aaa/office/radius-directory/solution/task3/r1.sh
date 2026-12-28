# Task 3: r1 asks radius1 first; the level in the Accept decides the shell's role. Local passwords only if
# radius1 doesn't answer at all.
echo '10.60.0.11 r1-lab-secret 3' > /etc/pam_radius_auth.conf; chmod 600 /etc/pam_radius_auth.conf
cat > /etc/pam.d/sshd <<'PAM'
# RADIUS decides when it answers: accept is final, reject is final (die). Only when it doesn't answer at all
# (authinfo_unavail) does the local password get a turn. privilege_level: Management-Privilege-Level -> Privilege
auth     [success=done authinfo_unavail=ignore default=die]  pam_radius_auth.so privilege_level
auth     required  pam_unix.so
account  required  pam_unix.so
session  required  pam_unix.so
session  optional  pam_radius_auth.so
PAM
