# Runs as root on ws1; does what alice would type. The lab's passphrase and password stand in for her typing them.
cat > /tmp/pyite-askpass <<'X'
#!/bin/sh
case "$1" in *assphrase*) echo blue-kettle-lab ;; *) echo tulip-meadow-42 ;; esac
X
chmod 755 /tmp/pyite-askpass
as_alice() { runuser -u alice -- env SSH_ASKPASS=/tmp/pyite-askpass SSH_ASKPASS_REQUIRE=force "$@" </dev/null; }
# Task 3: alice's key on bast1 and db1, and a Host db1 block that jumps through bast1
c=/home/alice/.ssh/config
grep -qi '^Host db1' "$c" 2>/dev/null || printf '\nHost db1\n    ProxyJump bast1\n' >> "$c"
chown alice:alice "$c"; chmod 600 "$c"
as_alice ssh -o StrictHostKeyChecking=accept-new bast1 true >/dev/null 2>&1 || true
as_alice ssh-copy-id -o StrictHostKeyChecking=accept-new -i /home/alice/.ssh/id_ed25519.pub bast1 >/dev/null 2>&1
as_alice ssh-copy-id -o StrictHostKeyChecking=accept-new -i /home/alice/.ssh/id_ed25519.pub db1 >/dev/null 2>&1
as_alice ssh -o StrictHostKeyChecking=accept-new db1 hostname >/dev/null 2>&1
true
