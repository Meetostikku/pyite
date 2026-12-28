# Task 1: remove every piece the intruder left: the timer and its service, the program, the added key.
systemctl disable --now dbus-helper.timer 2>/dev/null
systemctl stop dbus-helper.service 2>/dev/null
rm -f /etc/systemd/system/dbus-helper.timer /etc/systemd/system/dbus-helper.service /usr/local/sbin/dbus-helper
systemctl daemon-reload
systemctl reset-failed dbus-helper.service dbus-helper.timer 2>/dev/null
# the key whose fingerprint the journal shows for deploy's key logins (SHA256:W0VGHqdp...)
k=/home/deploy/.ssh/authorized_keys
[ -f $k ] && { grep -v 'AAAAC3NzaC1lZDI1NTE5AAAAIBZMHFSuuPY9tP5E8ZzUNITjANa0dEsh+B+J+d/HIml7' $k > $k.new; cat $k.new > $k; rm -f $k.new; }
true
