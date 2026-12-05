# Task 2: replace lo0's zebra container so it holds exactly the intended address
frr-api set replace '/frr-interface:lib/interface[name="lo0"]/frr-zebra:zebra' \
  '{"frr-zebra:zebra": {"ipv4-addrs": [{"ip": "10.255.10.1", "prefix-length": 32}], "enabled": true}}'
