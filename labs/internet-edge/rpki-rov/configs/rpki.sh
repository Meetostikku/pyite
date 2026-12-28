ip addr add 192.168.9.10/24 dev eth1
ip route replace default via 192.168.9.1
# The validated ROA payloads (VRPs) a real validator would have produced from the RPKI.
# One ROA: AS65003 (the bank) may originate 203.0.113.0/24, nothing longer.
mkdir -p /rpki
cat > /rpki/vrps.json <<'JSON'
{"roas": [{"prefix": "203.0.113.0/24", "maxLength": 24, "asn": "AS65003", "ta": "pyite"}]}
JSON
# RTR server on the IANA rpki-rtr port 323 (RFC 6810), re-reading the file every 10 s
nohup stayrtr -cache /rpki/vrps.json -checktime=false -refresh 10 -bind :323 >/var/log/stayrtr.log 2>&1 &
