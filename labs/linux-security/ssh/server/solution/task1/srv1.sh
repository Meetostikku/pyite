# Task 1: the office policy in a drop-in read before every other one (first value wins), and the vendor's file gone
cat > /etc/ssh/sshd_config.d/00-hardening.conf <<'X'
# Office SSH policy: keys only, never root. Named 00- so sshd reads it before any other drop-in.
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
X
rm -f /etc/ssh/sshd_config.d/10-vendor.conf
true
