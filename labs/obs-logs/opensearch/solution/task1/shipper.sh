# Task 1: the netlogs index template (PUT replaces it, so this can run again). OpenSearch may still be starting.
for i in $(seq 60); do os GET /_cluster/health 2>/dev/null | grep -q '"status":"\(green\|yellow\)"' && break; sleep 3; done
os PUT /_index_template/netlogs '{
  "index_patterns": ["netlogs-*"],
  "template": {
    "settings": {"number_of_replicas": 0},
    "mappings": {"properties": {
      "@timestamp": {"type": "date"},
      "host":       {"type": "keyword"},
      "program":    {"type": "keyword"},
      "severity":   {"type": "keyword"},
      "message":    {"type": "text"}
    }}
  }
}'
