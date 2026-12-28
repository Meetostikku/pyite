# Ticket 1: pam_faillock's records are never cleared by a successful login, so failures add up across
# successes. The account stack's pam_faillock.so line is what clears them.
grep -q pam_faillock /etc/pam.d/common-account || \
  sed -i '0,/^account/s//account\trequired\t\t\tpam_faillock.so\naccount/' /etc/pam.d/common-account
faillock --user tester --reset
