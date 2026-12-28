hostnamectl set-hostname srv1
sed -i 's/^127\.0\.1\.1\t.*/127.0.1.1\tsrv1.lab.example srv1/' /etc/hosts
