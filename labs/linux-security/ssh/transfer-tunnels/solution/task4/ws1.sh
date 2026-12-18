# Runs as root on ws1; does what alice would type. The lab's passphrase and password stand in for her typing them.
cat > /tmp/pyite-askpass <<'X'
#!/bin/sh
case "$1" in *assphrase*) echo blue-kettle-lab ;; *) echo tulip-meadow-42 ;; esac
X
chmod 755 /tmp/pyite-askpass
as_alice() { runuser -u alice -- env SSH_ASKPASS=/tmp/pyite-askpass SSH_ASKPASS_REQUIRE=force "$@" </dev/null; }
# Task 4: a local forward: ws1's 127.0.0.1:8080 leads to db1's own 127.0.0.1:8080
ss -Hltn 'sport = :8080' | grep -q . || as_alice ssh -f -N -o ExitOnForwardFailure=yes -L 8080:127.0.0.1:8080 db1 >/dev/null 2>&1
true
