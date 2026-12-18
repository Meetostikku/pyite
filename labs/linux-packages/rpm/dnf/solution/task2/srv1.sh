dnf -q provides /usr/lib64/libonig.so.5 | awk 'NR==1 {print $1}' | sed 's/-[0-9].*//' > /root/answers/provides
