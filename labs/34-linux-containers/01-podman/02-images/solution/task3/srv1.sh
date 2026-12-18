echo 'Contact: ops@example.net' >> /root/motd/motd.txt
podman build -t reg1:5000/lab/motd:2 /root/motd
podman push reg1:5000/lab/motd:2
