# Task 4: the netlogs-* index pattern in Dashboards (overwrite: this can run again). Dashboards may still be starting.
for i in $(seq 60); do curl -s -o /dev/null -w '%{http_code}' -u "admin:$OS_PW" http://127.0.0.1:5601/api/status | grep -q 200 && break; sleep 3; done
curl -s -u "admin:$OS_PW" -X POST 'http://127.0.0.1:5601/api/saved_objects/index-pattern/netlogs?overwrite=true' \
  -H 'osd-xsrf: true' -H 'Content-Type: application/json' \
  -d '{"attributes": {"title": "netlogs-*", "timeFieldName": "@timestamp"}}'
echo
