# Task 1: seconds until a 32-bit byte counter wraps, at the rate measured in lab 1
r=$(tr -dc 0-9 < /root/r1-eth1-bps.txt)
echo $(( 4294967296 * 8 / r )) > /root/wrap-seconds.txt
