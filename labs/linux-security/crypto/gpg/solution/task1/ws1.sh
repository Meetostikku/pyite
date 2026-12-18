# Task 1 (ws1): alice's key pair, and its public half copied to srv1's drop folder.
# No passphrase, only so that the lab's checks and Start solved can use the key unattended.
su - alice -c "gpg --batch --list-secret-keys alice@office.test" >/dev/null 2>&1 || \
  su - alice -c "gpg --batch --passphrase '' --quick-gen-key 'Alice <alice@office.test>' default default 1y" >/dev/null 2>&1
su - alice -c "gpg --batch --yes --armor --output alice.asc --export alice@office.test"
su - alice -c "scp -o BatchMode=yes alice.asc alice@192.168.1.10:/srv/drop/"
