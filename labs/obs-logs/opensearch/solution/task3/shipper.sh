# Task 3: the netlogs-7d policy (a second PUT without its seq_no is refused: the policy stays as it was),
# then attach it to the index that already exists (an index that has it already reports a failure, harmlessly)
os PUT /_plugins/_ism/policies/netlogs-7d '{
  "policy": {
    "description": "network logs: delete each daily index after 7 days",
    "default_state": "hot",
    "states": [
      {"name": "hot", "actions": [],
       "transitions": [{"state_name": "delete", "conditions": {"min_index_age": "7d"}}]},
      {"name": "delete", "actions": [{"delete": {}}], "transitions": []}
    ],
    "ism_template": {"index_patterns": ["netlogs-*"], "priority": 100}
  }
}'
for i in $(seq 30); do os GET '/_cat/indices/netlogs-*?h=index' | grep -q netlogs && break; sleep 2; done
os POST '/_plugins/_ism/add/netlogs-*' '{"policy_id": "netlogs-7d"}'
