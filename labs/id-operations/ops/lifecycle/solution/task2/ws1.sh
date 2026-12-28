# the measurement, and how long srv1 still let alice in with the ticket she held, in this run
mkdir -p /root/answers
office-probe alice 75 </dev/null
f=$(ls -t /var/lib/office-probe/run-*.txt | head -1)
sed -n -E 's/.*srv1 over SSH, with the ticket already held: *(STILL IN|refused) after ([0-9]+) s.*/\2/p' "$f" > /root/answers/still-in
cat /root/answers/still-in
