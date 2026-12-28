# Task 2: r1 asks radius1, then radius2 if radius1 doesn't answer in 3 seconds
printf '10.60.0.11 r1-lab-secret 3\n10.60.0.12 r1-lab-secret 3\n' > /etc/pam_radius_auth.conf; chmod 600 /etc/pam_radius_auth.conf
