# Task 4: ssh adds the key to a running agent the first time it is unlocked
c=/home/alice/.ssh/config
grep -qi '^ *AddKeysToAgent' "$c" 2>/dev/null || printf 'Host *\n    AddKeysToAgent yes\n' >> "$c"
chown alice:alice "$c"; chmod 600 "$c"
true
