cat > /rpki/vrps.json <<'JSON'
{
  "roas": [
    {"prefix": "203.0.113.0/24", "maxLength": 24, "asn": "AS65003", "ta": "pyite"}
  ],
  "aspas": [
    {"customer_asid": 65001, "providers": [65002]},
    {"customer_asid": 65002, "providers": [0]},
    {"customer_asid": 65003, "providers": [65002]},
    {"customer_asid": 65010, "providers": [65001, 65002]}
  ]
}
JSON
