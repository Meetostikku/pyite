# Task 2 (ws1): alice fetches bob's public key, imports it and certifies it (after comparing fingerprints with bob)
su - alice -c "scp -o BatchMode=yes alice@192.168.1.10:/srv/drop/bob.asc ."
su - alice -c "gpg --batch --import bob.asc" 2>/dev/null
FPR=$(su - alice -c "gpg --batch --with-colons --fingerprint bob@office.test" | awk -F: '$1=="fpr"{print $10; exit}')
su - alice -c "gpg --batch --yes --quick-lsign-key $FPR" 2>/dev/null
true
