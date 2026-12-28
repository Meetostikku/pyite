#!/usr/bin/env bash
# Task 5: the pod MTU, the largest ping payload that crosses with Don't Fragment set, and Geneve's bytes per packet.
set -euo pipefail
mkdir -p /root/answers
touch /root/answers/ovn
sed -i '/^pod_mtu=/d; /^max_df_payload=/d; /^geneve_bytes=/d' /root/answers/ovn
printf 'pod_mtu=1400\nmax_df_payload=1372\ngeneve_bytes=58\n' >>/root/answers/ovn
