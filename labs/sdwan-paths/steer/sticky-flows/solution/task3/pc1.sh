# a long transfer to srv (port 5201), in the background
setsid sh -c 'iperf3 -c 10.0.0.10 -p 5201 -t 60 -b 2M > /tmp/long.log 2>&1' </dev/null >/dev/null 2>&1 &
sleep 4
