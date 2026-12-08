mkdir -p /root/answers
rm -f /root/answers/web.pcap
timeout 10 tcpdump -i eth1 -n -c 3 -w /root/answers/web.pcap 'tcp port 80' 2>/dev/null &
sleep 2
curl -s -m 3 http://192.168.2.10/ >/dev/null
wait
