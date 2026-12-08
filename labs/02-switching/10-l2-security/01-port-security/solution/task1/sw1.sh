bridge fdb replace 02:00:00:00:00:66 dev eth3 master static
bridge link set dev eth3 locked on learning off
ip link set eth3 down
ip link set eth3 up
