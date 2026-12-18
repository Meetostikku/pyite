# Task 1 (srv1): bob's key pair, and its public half in the drop folder.
# No passphrase, only so that the lab's checks and Start solved can use the key unattended.
su - bob -c "gpg --batch --list-secret-keys bob@office.test" >/dev/null 2>&1 || \
  su - bob -c "gpg --batch --passphrase '' --quick-gen-key 'Bob <bob@office.test>' default default 1y" >/dev/null 2>&1
su - bob -c "gpg --batch --yes --armor --output /srv/drop/bob.asc --export bob@office.test"
