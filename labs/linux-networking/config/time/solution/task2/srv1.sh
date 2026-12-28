timedatectl set-timezone Europe/Berlin
# srv1's stratum from chronyc tracking, once chronyd has selected ns1 (Reference ID C0A8020A)
for i in $(seq 60); do chronyc -n -c tracking | grep -q '^C0A8020A,' && break; sleep 1; done
mkdir -p /root/answers
chronyc -n -c tracking | cut -d, -f3 > /root/answers/stratum
