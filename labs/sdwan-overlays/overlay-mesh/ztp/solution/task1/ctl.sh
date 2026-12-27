grep -q '^  br4:' /etc/sdwan/intent.yaml || cat >> /etc/sdwan/intent.yaml <<'YAML'
  br4:
    {index: 4, as: 65104, region: b, router_id: 10.4.0.1, lan: 10.4.0.0/24,
     wan: {mpls: 172.16.4.2, inet: 203.0.113.14}}
YAML
sdwan-ctl publish
# the solution uses a fixed test token; the workbook lets sdwan-ctl pick a random one
sdwan-ctl token br4 --token ztp-solution-br4-3c9e
