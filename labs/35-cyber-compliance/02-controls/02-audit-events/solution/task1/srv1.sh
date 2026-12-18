# Task 1: cause one event of each type the plan lists for AU-2, then collect them from the journal.
faillock --user bob --reset 2>/dev/null
bad-logins bob 127.0.0.1 1 >/dev/null
bad-logins alice 127.0.0.1 1 Lab-alice-1 >/dev/null
echo Lab-alice-1 | su - alice -c 'sudo -S -k id -u' >/dev/null 2>&1
useradd -m au2test; userdel -r au2test 2>/dev/null
sleep 1
{
  echo "AU-2 / AU-3 evidence for srv1, collected $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "event types (SSP AU-2a): logons (success and failure), use of sudo, account creation and deletion"
  echo
  journalctl --since '-10min' --no-pager -o short-iso-precise -t sshd-session -t sudo -t useradd -t userdel \
    | grep -E 'Failed password|Accepted password|COMMAND=|new user|delete user'
} > /root/evidence/AU-2.txt
