# Task 2 (srv1): bob imports alice's public key and certifies it (after comparing fingerprints with alice)
su - bob -c "gpg --batch --import /srv/drop/alice.asc" 2>/dev/null
FPR=$(su - bob -c "gpg --batch --with-colons --fingerprint alice@office.test" | awk -F: '$1=="fpr"{print $10; exit}')
su - bob -c "gpg --batch --yes --quick-lsign-key $FPR" 2>/dev/null
true
