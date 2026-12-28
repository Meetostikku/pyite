# Task 3: the evidence an assessor collects for AC-7: the settings, and the test with its result.
faillock --user tester --reset
{
  echo "AC-7 evidence for srv1, collected $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo; echo "== examine: /etc/security/faillock.conf"; grep -v '^#' /etc/security/faillock.conf | grep .
  echo; echo "== examine: PAM stack (/etc/pam.d/common-auth, common-account)"
  grep -h pam_faillock /etc/pam.d/common-auth /etc/pam.d/common-account
  echo; echo "== test: five wrong passwords for tester, then the right one"
  bad-logins tester 127.0.0.1 5
  bad-logins tester 127.0.0.1 1 Lab-tester-1
  echo; echo "== test: faillock --user tester"; faillock --user tester
  echo; echo "== test: the journal"; journalctl -u ssh --since '-2min' --no-pager -o short-iso | grep -i 'faillock\|locked'
} > /root/evidence/AC-7.txt 2>&1
faillock --user tester --reset
