# Ticket 3: alice's own known_hosts still holds the key of the server srv1 was before it was rebuilt.
# Remove that entry, then trust the new key; in the workbook its fingerprint is checked on srv1's console first.
su - alice -c 'ssh-keygen -q -R srv1 >/dev/null 2>&1; ssh-keyscan -q -t ed25519 srv1 >> ~/.ssh/known_hosts 2>/dev/null'
