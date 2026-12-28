# Task 2: alice's ed25519 key pair, protected with the lab's passphrase (kept if it exists already)
runuser -u alice -- mkdir -p -m 700 /home/alice/.ssh
[ -f /home/alice/.ssh/id_ed25519 ] || runuser -u alice -- ssh-keygen -q -t ed25519 -N blue-kettle-lab -f /home/alice/.ssh/id_ed25519 </dev/null
true
