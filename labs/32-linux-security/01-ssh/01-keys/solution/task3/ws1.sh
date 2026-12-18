# Runs as root on ws1; does what alice would type. The lab's passphrase and password stand in for her typing them.
cat > /tmp/pyite-askpass <<'X'
#!/bin/sh
case "$1" in *assphrase*) echo blue-kettle-lab ;; *) echo tulip-meadow-42 ;; esac
X
chmod 755 /tmp/pyite-askpass
as_alice() { runuser -u alice -- env SSH_ASKPASS=/tmp/pyite-askpass SSH_ASKPASS_REQUIRE=force "$@" </dev/null; }
# Task 3: install alice's public key in srv1's authorized_keys with ssh-copy-id (asks for her password once)
as_alice ssh-copy-id -i /home/alice/.ssh/id_ed25519.pub alice@srv1 >/dev/null 2>&1
true
