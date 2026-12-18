ip addr add 192.168.9.10/24 dev eth1
ip route replace default via 192.168.9.1
mkdir -p /rpki
cat > /rpki/vrps.json <<'JSON'
{"roas": [
  {"prefix": "203.0.113.0/24", "maxLength": 24, "asn": "AS65011", "ta": "pyite"},
  {"prefix": "198.18.0.0/15", "maxLength": 24, "asn": "AS65020", "ta": "pyite"},
  {"prefix": "198.51.100.0/24", "maxLength": 24, "asn": "AS65003", "ta": "pyite"}
]}
JSON
nohup stayrtr -cache /rpki/vrps.json -checktime=false -refresh 10 -bind :323 >/var/log/stayrtr.log 2>&1 &
