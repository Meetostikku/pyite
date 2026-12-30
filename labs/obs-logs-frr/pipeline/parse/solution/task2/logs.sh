# Task 2: Alloy gives FRR's lines a kind label, one of a few fixed values, decided by what the line says.
# A new loki.process component sits between the syslog listener and loki.write: the listener's forward_to
# now points at it. (Only once: a later step's start applies this solution again.)
grep -q '^loki.process "kind"' /etc/alloy/config.alloy || {
sed -i 's/^  forward_to    = \[loki.write.local_loki.receiver\]$/  forward_to    = [loki.process.kind.receiver]/' /etc/alloy/config.alloy
cat >> /etc/alloy/config.alloy <<'ALLOY'

// 4. kind: a label with two fixed values, decided by what a BGP line says
loki.process "kind" {
  stage.match {
    selector = "{app=\"bgpd\"} |= \"bgp_update_receive\""
    stage.static_labels {
      values = { kind = "update" }
    }
  }
  stage.match {
    selector = "{app=\"bgpd\"} |~ \"%ADJCHANGE|%NOTIFICATION\""
    stage.static_labels {
      values = { kind = "session" }
    }
  }
  forward_to = [loki.write.local_loki.receiver]
}
ALLOY
}
svc restart alloy
