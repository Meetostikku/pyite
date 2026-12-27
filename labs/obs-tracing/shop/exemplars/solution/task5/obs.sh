# Task 5: wait for the page, then take a slow order's trace ID from an exemplar and open its trace
i=0; until curl -s http://127.0.0.1:9090/api/v1/alerts | grep -q '"state":"firing"' || [ $i -ge 20 ]; do sleep 3; i=$((i + 1)); done
sleep 15   # the trace is in Jaeger only after the SDK's batch and the Collector's decision_wait
now=$(date +%s)
tid=$(curl -s "http://127.0.0.1:9090/api/v1/query_exemplars?query=shop_order_duration_seconds_bucket&start=$((now - 120))&end=$now" |
  jq -r '[.data[].exemplars[] | select((.value | tonumber) > 0.25 and .timestamp < now - 15)][-1].labels.trace_id')
echo "trace $tid"
curl -s "http://127.0.0.1:16686/api/v3/traces/$tid" | jq -c '.result.resourceSpans[].scopeSpans[].spans[] | {name, kind}'
