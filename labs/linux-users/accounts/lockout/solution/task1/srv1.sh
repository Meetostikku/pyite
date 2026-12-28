# Task 1: turn on Debian's pwquality profile, which puts pam_pwquality in front of pam_unix in common-password.
grep -q pam_pwquality /etc/pam.d/common-password || pam-auth-update --enable pwquality
grep -E '^password' /etc/pam.d/common-password
