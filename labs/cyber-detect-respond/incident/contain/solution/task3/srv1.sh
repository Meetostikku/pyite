# Task 3: lock deploy (password locked and the account expired, so no login works, not even with a key),
# then end every process the account still runs, which closes the attacker's open SSH session.
usermod --lock --expiredate 1 deploy
pkill -KILL -u deploy 2>/dev/null
true
