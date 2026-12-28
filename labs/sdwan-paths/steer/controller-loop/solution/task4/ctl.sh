# the controller goes away for 40 seconds, then comes back
pkill -f "sdwan-ctl serve"
(setsid sh -c 'sleep 40; exec sdwan-ctl serve' </dev/null >/dev/null 2>&1 &)
true
