# Task 4: the office's lockout policy: 4 failures in a row lock the account for 20 minutes.
f=/etc/security/faillock.conf
sed -i -E '/^# Office policy/d; /^[[:space:]]*(deny|unlock_time)[[:space:]]*=/d' "$f"
printf '# Office policy: 4 failures in a row lock the account for 20 minutes.\ndeny = 4\nunlock_time = 1200\n' >> "$f"
grep -Ev '^[[:space:]]*(#|$)' "$f"
