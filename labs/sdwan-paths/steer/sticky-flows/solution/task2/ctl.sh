# bulk: per flow instead, each connection kept on the path it started on
sed -i 's/^    spread: packet .*/    sticky: true                  # a flow keeps the path it started on (its connection mark)/' /etc/sdwan/intent.yaml
sdwan-ctl publish
sleep 6
