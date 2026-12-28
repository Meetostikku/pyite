# Task 2: the office's password policy, in a drop-in file of its own.
mkdir -p /etc/security/pwquality.conf.d
cat > /etc/security/pwquality.conf.d/office.conf <<'CONF'
# Office password policy: at least 12 characters, from at least 3 of the 4 classes.
minlen = 12
minclass = 3
CONF
