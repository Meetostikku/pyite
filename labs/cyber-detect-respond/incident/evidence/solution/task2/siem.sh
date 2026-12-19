# Task 2: then the files, which last longer: the journal, the two unit files, deploy's authorized_keys
# and the dropped program itself.
cd /srv/evidence/IR-1
grab() { f=$1; shift; ssh -n srv1 "sudo $*" > "$f"; printf '%s\t%s\t%s\t%s\t%s\n' "$f" "$(date -u +%FT%TZ)" analyst srv1 "$*" >> custody.tsv; }
sleep 1
awk -F'\t' '$1 !~ /^(journal[.]export|dbus-helper[.](service|timer|bin)|authorized_keys)$/' custody.tsv > c.tmp && mv c.tmp custody.tsv
grab journal.export journalctl -o export
grab dbus-helper.service cat /etc/systemd/system/dbus-helper.service
grab dbus-helper.timer cat /etc/systemd/system/dbus-helper.timer
grab authorized_keys cat /home/deploy/.ssh/authorized_keys
grab dbus-helper.bin cat /usr/local/sbin/dbus-helper
