# a local account on srv1 that the domain never knew about: the leaver process never saw it
pkill -KILL -u dave 2>/dev/null; userdel -r dave 2>/dev/null; true
getent passwd dave || echo "no account dave on srv1"
