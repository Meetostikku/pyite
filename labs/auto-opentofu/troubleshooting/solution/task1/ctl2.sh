# Ticket 1: the apply Sam left waiting for "yes" on ctl2 holds prod's state lock. Interrupt it, as Ctrl-C would:
# OpenTofu cancels and releases the lock (closing its PostgreSQL session releases it too).
pkill -INT -x tofu 2>/dev/null
sleep 3
pkill -f 'sleep infinity' 2>/dev/null
true
