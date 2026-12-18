cat > /rpki/vrps.json <<'JSON'
{"roas": [
  {"prefix": "203.0.113.0/24", "maxLength": 24, "asn": "AS65010", "ta": "pyite"},
  {"prefix": "198.18.0.0/15", "maxLength": 24, "asn": "AS65020", "ta": "pyite"},
  {"prefix": "198.51.100.0/24", "maxLength": 24, "asn": "AS65003", "ta": "pyite"}
]}
JSON
sleep 20
