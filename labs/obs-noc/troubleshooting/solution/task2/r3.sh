# Ticket 2: r3's clock is 45 s behind; set it right (on these routers the clock's offset is in /etc/pyite/clock)
echo offset_seconds=0 > /etc/pyite/clock
