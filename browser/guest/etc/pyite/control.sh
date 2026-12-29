#!/bin/sh
# Serial 0: the page's command channel. No echo, no prompt: the page frames every command (pyite-do).
export PATH=/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin HOME=/root PS1="" TERM=dumb
cd /root
stty -echo -onlcr 2>/dev/null
echo PYITE_CONTROL_READY
exec /bin/sh
