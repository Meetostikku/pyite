sed -i 's/^topology: regional /topology: hub-spoke/' /etc/sdwan/intent.yaml
sdwan-ctl publish
