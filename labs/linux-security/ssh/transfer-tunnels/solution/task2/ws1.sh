# Runs as root on ws1; does what alice would type. The lab's passphrase and password stand in for her typing them.
cat > /tmp/pyite-askpass <<'X'
#!/bin/sh
case "$1" in *assphrase*) echo blue-kettle-lab ;; *) echo tulip-meadow-42 ;; esac
X
chmod 755 /tmp/pyite-askpass
as_alice() { runuser -u alice -- env SSH_ASKPASS=/tmp/pyite-askpass SSH_ASKPASS_REQUIRE=force "$@" </dev/null; }
# Task 2: the site folder to srv1 with rsync, keeping times and permissions
as_alice rsync -a /home/alice/site/ srv1:site/ >/dev/null 2>&1
true
