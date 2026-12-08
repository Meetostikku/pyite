# Ticket 3: "sufficient" treats a RADIUS reject like no answer, so pam_unix gets a turn either way.
# RADIUS's answer must be final; only when it doesn't answer (authinfo_unavail) may pam_unix try.
sed -i 's/^auth *sufficient *pam_radius_auth.so/auth     [success=done authinfo_unavail=ignore default=die]  pam_radius_auth.so/' /etc/pam.d/sshd
