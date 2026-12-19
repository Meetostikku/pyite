# Task 1: the volatile evidence first, in SP 800-86's order (connections, logins, the running program,
# processes), collected from siem over SSH so nothing is written on srv1's disk.
# Each item: run the command on srv1, save the output on siem, log who, what, when, where and how.
mkdir -p /srv/evidence/IR-1 && cd /srv/evidence/IR-1
grab() { f=$1; shift; ssh -n srv1 "sudo $*" > "$f"; printf '%s\t%s\t%s\t%s\t%s\n' "$f" "$(date -u +%FT%TZ)" analyst srv1 "$*" >> custody.tsv; }
[ -s custody.tsv ] || printf 'item\tcollected_utc\tcollected_by\tsource\tcommand\n' > custody.tsv
awk -F'\t' '$1 !~ /^(processes|connections|implant-exe|logins)[.]txt$/' custody.tsv > c.tmp && mv c.tmp custody.tsv
# the implant runs for about 18 of every 20 seconds: wait until it runs, so its connection and program are caught
for i in $(seq 30); do
  ssh -n srv1 'pgrep -x dbus-helper' >/dev/null && break; sleep 1
done
grab connections.txt ss -tanp
grab logins.txt 'sh -c "who; loginctl list-sessions --no-pager"'
grab implant-exe.txt 'sh -c "p=\$(pgrep -x dbus-helper | head -1); ls -l /proc/\$p/exe; sha256sum /proc/\$p/exe; tr \"\\0\" \" \" < /proc/\$p/cmdline; echo"'
grab processes.txt ps -eo pid,ppid,user,lstart,cmd
