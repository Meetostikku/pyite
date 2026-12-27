# Task 1: the volatile evidence first, in SP 800-86's order (connections, logins, the running program,
# processes), collected from siem over SSH so nothing is written on srv1's disk.
# Each item: run the command on srv1, save the output on siem, log who, what, when, where and how.
mkdir -p /srv/evidence/IR-1 && cd /srv/evidence/IR-1
grab() { f=$1; shift; ssh -n srv1 "sudo $*" > "$f"; printf '%s\t%s\t%s\t%s\t%s\n' "$f" "$(date -u +%FT%TZ)" analyst srv1 "$*" >> custody.tsv; }
[ -s custody.tsv ] || printf 'item\tcollected_utc\tcollected_by\tsource\tcommand\n' > custody.tsv
# the implant runs only while a poll is open (at most 18 of every 20 seconds): wait for a poll to start, so the
# whole window is left for the four items; if the poll still ends mid-way, collect all four again at the next one
for try in 1 2 3 4; do
  awk -F'\t' '$1 !~ /^(processes|connections|implant-exe|logins)[.]txt$/' custody.tsv > c.tmp && mv c.tmp custody.tsv
  for i in $(seq 30); do ssh -n srv1 'pgrep -x dbus-helper' >/dev/null || break; sleep 1; done
  for i in $(seq 30); do ssh -n srv1 'pgrep -x dbus-helper' >/dev/null && break; sleep 1; done
  grab connections.txt ss -tanp
  grab logins.txt 'sh -c "who; loginctl list-sessions --no-pager"'
  grab implant-exe.txt 'sh -c "p=\$(pgrep -x dbus-helper | head -1); ls -l /proc/\$p/exe; sha256sum /proc/\$p/exe; tr \"\\0\" \" \" < /proc/\$p/cmdline; echo"'
  grab processes.txt ps -eo pid,ppid,user,lstart,cmd
  grep -q 203.0.113.99:8080 connections.txt && grep -Eq '^[0-9a-f]{64} +/proc/[0-9]+/exe' implant-exe.txt &&
    grep -q dbus-helper processes.txt && break
done
