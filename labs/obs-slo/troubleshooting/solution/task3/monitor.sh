# Ticket 3: the "Error budget spent" panel showed slo:period_error_budget_remaining:ratio, the budget LEFT.
# Spent is 1 minus that. Grafana reads the file again within 10 seconds.
python3 - <<'PY'
import json
p = "/var/lib/grafana/dashboards/web1-slo.json"
d = json.load(open(p))
for panel in d["panels"]:
    if panel["title"] == "Error budget spent":
        panel["targets"][0]["expr"] = '1 - slo:period_error_budget_remaining:ratio{sloth_service="web1", sloth_slo="availability"}'
json.dump(d, open(p, "w"), indent=1)
PY
sleep 12
