# Task 2: the organization-defined parameters from /etc/ssp/parameters.txt, in faillock.conf.
cat > /etc/security/faillock.conf <<'CONF'
# AC-7 parameters (system security plan for srv1)
# log locked-account attempts and the user names of failed logins
audit
# a: 5 consecutive invalid logon attempts within 15 minutes
deny = 5
fail_interval = 900
# b: then lock the account for 30 minutes
unlock_time = 1800
CONF
faillock --user tester --reset
