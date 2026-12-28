# the time dc1 recorded alice's last userAccountControl change, as log1 has it
mkdir -p /root/answers
for i in $(seq 30); do l=$(grep -hi "alice" /var/log/office/dc1.log | grep -i userAccountControl | tail -1); [ -n "$l" ] && break; sleep 2; done
echo "$l"
echo "$l" | grep -oE '[0-9]{2}:[0-9]{2}:[0-9]{2}' | head -1 > /root/answers/alice-disabled
cat /root/answers/alice-disabled
