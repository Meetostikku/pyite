# Task 3: retention. Loki keeps lines 31 days (744h), and FRR's update lines only 24 hours; its compactor
# applies it.
# (only once: a later step's start applies this solution again)
grep -q '^  retention_period:' /etc/loki/loki.yaml || sed -i 's/^  split_queries_by_interval: 24h$/  split_queries_by_interval: 24h\n  retention_period: 744h\n  retention_stream:\n    - selector: '"'"'{kind="update"}'"'"'\n      priority: 1\n      period: 24h/' /etc/loki/loki.yaml
grep -q '^compactor:' /etc/loki/loki.yaml || cat >> /etc/loki/loki.yaml <<'YML'

compactor:
  working_directory: /var/lib/loki/compactor
  compaction_interval: 10m
  retention_enabled: true
  delete_request_store: filesystem
  retention_delete_delay: 2h
YML
svc restart loki
