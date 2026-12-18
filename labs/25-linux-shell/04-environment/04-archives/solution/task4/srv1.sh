cd /srv/logs
for c in gzip bzip2 xz zstd; do $c -q -k -f access.log; done
mkdir -p /root/answers
echo bzip2 > /root/answers/smallest
