# voice's media is UDP, not TCP: correct the class and publish
sed -i 's/match: {tcp: 4000-4999}/match: {udp: 4000-4999}/' /etc/sdwan/intent.yaml
sdwan-ctl publish
