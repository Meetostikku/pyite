# Task 1: open the incident record with the account, the source and the first successful login,
# read from srv1's journal (the time in UTC, to the second).
# (first wait until the intrusion that the lab starts with is complete: timer running, session open)
for i in $(seq 90); do
  ssh -n srv1 'systemctl is-active -q dbus-helper.timer && pgrep -u deploy -x sleep >/dev/null' 2>/dev/null && break; sleep 2
done
for i in $(seq 75); do
  line=$(ssh -n srv1 'sudo journalctl -u ssh -o short-unix -g "Accepted password for deploy" | head -1')
  [ -n "$line" ] && break; sleep 2
done
t=$(date -u -d "@${line%%.*}" +%Y-%m-%dT%H:%M:%SZ)
src=$(echo "$line" | grep -o 'from [0-9.]*' | cut -d' ' -f2)
cat > /root/cases/IR-1.md <<MD
# IR-1: srv1 compromised through the deploy account

- Opened from: SOC-1 (SSHBruteForce, escalated)
- Account: deploy
- Source: $src
- First login: $t
- What it ran: added an SSH key to deploy, installed /usr/local/sbin/dbus-helper and dbus-helper.timer with sudo
MD
