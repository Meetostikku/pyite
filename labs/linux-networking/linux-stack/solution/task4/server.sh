ethtool -K eth1 gro on
timeout 5 tcpdump -n -i eth1 -w /tmp/gro.pcap 'tcp src port 5201 and greater 200' 2>/dev/null &
sleep 0.5
# client uploads to server: -R makes client's iperf3 (port 5201) send, so the data comes from port 5201
iperf3 -c 192.168.1.10 -R -b 15M -t 3 >/dev/null
wait
mkdir -p /root/answers
tcpdump -n -r /tmp/gro.pcap 2>/dev/null | grep -o 'length [0-9]*' | sort | uniq -c | sort -rn | head -1 | awk '{print $3}' > /root/answers/gro-length
