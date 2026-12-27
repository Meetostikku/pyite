mkdir -p /root/answers
curl -s -m 3 http://192.168.2.10:9999/
echo $? > /root/answers/curl-exit
