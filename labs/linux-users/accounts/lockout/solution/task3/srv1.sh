# Task 3: count failed logins. preauth goes before pam_unix, authfail right after it, and pam_unix's jump
# grows from 1 to 2 so that a right password still skips both authfail and pam_deny.
f=/etc/pam.d/common-auth
if ! grep -q pam_faillock.so "$f"; then
  sed -i -E 's/^auth([[:space:]]+)\[success=1 default=ignore\]([[:space:]]+pam_unix\.so.*)$/auth\trequired\t\t\tpam_faillock.so preauth\nauth\1[success=2 default=ignore]\2\nauth\t[default=die]\t\t\tpam_faillock.so authfail/' "$f"
fi
# the account stack clears a user's records after a login that succeeds
grep -q pam_faillock.so /etc/pam.d/common-account || \
  sed -i '0,/^account/s//account\trequired\t\t\tpam_faillock.so\naccount/' /etc/pam.d/common-account
grep -E '^auth' "$f"
