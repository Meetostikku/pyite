# Task 1: put pam_faillock in the authentication stack every PAM service on srv1 includes (common-auth),
# and in the account stack, which clears a user's record after a successful login.
cat > /etc/pam.d/common-auth <<'PAM'
# AC-7 (system security plan for srv1): count failed logins per account and lock the account.
auth	required			pam_faillock.so preauth
auth	[success=2 default=ignore]	pam_unix.so nullok
auth	[default=die]			pam_faillock.so authfail
auth	requisite			pam_deny.so
auth	required			pam_permit.so
PAM
grep -q pam_faillock /etc/pam.d/common-account || \
  sed -i '0,/^account/s//account\trequired\t\t\tpam_faillock.so\naccount/' /etc/pam.d/common-account
faillock --user tester --reset
