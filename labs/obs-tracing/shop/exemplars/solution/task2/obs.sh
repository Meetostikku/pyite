# Task 2: the latency SLO's burn-rate alert, then Prometheus reads its rules again
cat > /etc/prometheus/rules/shop-slo.yml <<'YAML'
# The shop's latency SLO: 99% of orders answered within 250 ms; the error budget is the other 1%.
# Burn rate = the share of slow orders / 0.01. The page fires above 14.4 on a long and a short window, the
# SRE workbook's first row with its 1 hour and 5 minutes scaled down to 6 minutes and 30 seconds for a lab.
groups:
  - name: shop-latency-slo
    rules:
      - record: shop:order_slow_ratio:rate6m
        expr: 1 - sum(rate(shop_order_duration_seconds_bucket{le="0.25"}[6m])) / sum(rate(shop_order_duration_seconds_count[6m]))
      - record: shop:order_slow_ratio:rate30s
        expr: 1 - sum(rate(shop_order_duration_seconds_bucket{le="0.25"}[30s])) / sum(rate(shop_order_duration_seconds_count[30s]))
      - alert: ShopLatencyBudgetBurn
        expr: shop:order_slow_ratio:rate6m / 0.01 > 14.4 and shop:order_slow_ratio:rate30s / 0.01 > 14.4
        labels:
          severity: page
        annotations:
          summary: "Orders are using the latency budget {{ $value | humanize }} times too fast"
YAML
promtool check rules /etc/prometheus/rules/shop-slo.yml
kill -HUP $(pidof prometheus)
sleep 2
