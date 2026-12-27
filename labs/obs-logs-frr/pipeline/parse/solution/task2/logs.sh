# Task 2: Promtail gives FRR's lines a kind label, one of a few fixed values, decided by what the line says
# (only once: a later step's start applies this solution again)
grep -q '^    pipeline_stages:' /etc/promtail/promtail.yaml || cat >> /etc/promtail/promtail.yaml <<'YML'
    pipeline_stages:
      - match:
          selector: '{app="bgpd"} |= "bgp_update_receive"'
          stages:
            - static_labels: {kind: update}
      - match:
          selector: '{app="bgpd"} |~ "%ADJCHANGE|%NOTIFICATION"'
          stages:
            - static_labels: {kind: session}
YML
svc restart promtail
