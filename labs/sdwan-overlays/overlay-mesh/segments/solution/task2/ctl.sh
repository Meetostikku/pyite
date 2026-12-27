sed -i 's/^    topology: full-mesh/    topology: hub-spoke/' /etc/sdwan/intent.yaml
sdwan-ctl publish
