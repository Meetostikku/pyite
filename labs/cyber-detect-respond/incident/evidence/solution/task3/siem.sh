# Task 3: a SHA-256 manifest of every evidence file, checked straight away.
cd /srv/evidence/IR-1
sha256sum processes.txt connections.txt implant-exe.txt logins.txt journal.export dbus-helper.service \
  dbus-helper.timer authorized_keys dbus-helper.bin > SHA256SUMS
sha256sum -c SHA256SUMS
