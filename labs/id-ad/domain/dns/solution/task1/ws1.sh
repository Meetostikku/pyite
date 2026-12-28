mkdir -p /root/answers
host -t SRV _ldap._tcp.dc._msdcs.ad.harbor.test | awk '{print $NF}' | head -1 > /root/answers/dc-for-ldap
