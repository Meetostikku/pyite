# Runs as root on ws1; does what alice would type. The lab's passphrase and password stand in for her typing them.
cat > /tmp/pyite-askpass <<'X'
#!/bin/sh
case "$1" in *assphrase*) echo blue-kettle-lab ;; *) echo tulip-meadow-42 ;; esac
X
chmod 755 /tmp/pyite-askpass
as_alice() { runuser -u alice -- env SSH_ASKPASS=/tmp/pyite-askpass SSH_ASKPASS_REQUIRE=force "$@" </dev/null; }
# Task 5: a remote forward: srv1's 127.0.0.1:9000 leads back to ws1's 127.0.0.1:8000
pgrep -u alice -f -- '-R 9000:' >/dev/null || as_alice ssh -f -N -o ExitOnForwardFailure=yes -R 9000:127.0.0.1:8000 srv1 >/dev/null 2>&1
true
