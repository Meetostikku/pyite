ethtool -K eth1 tx on tso on gso on
timeout 4 tcpdump -n -i eth1 -w /tmp/gso.pcap 'tcp dst port 5201 and greater 200' 2>/dev/null &
sleep 0.5
iperf3 -c 192.168.2.10 -b 15M -t 3 >/dev/null
wait
mkdir -p /root/answers
tcpdump -n -r /tmp/gso.pcap 2>/dev/null | grep -o 'length [0-9]*' | sort | uniq -c | sort -rn | head -1 | awk '{print $3}' > /root/answers/gso-length
