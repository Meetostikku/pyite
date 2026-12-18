# Task 3: version 2 of the intent, deployed and validated by the pipeline
jq '.["frr-interface:interface"][0].description = "prod-loopback-v2"' /opt/netops/intent/r1-lo0.json > /tmp/r1-lo0.json
mv /tmp/r1-lo0.json /opt/netops/intent/r1-lo0.json
/opt/netops/deploy.sh
