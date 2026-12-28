grep -qx 'umask 027' /home/alice/.profile || echo 'umask 027' >> /home/alice/.profile
