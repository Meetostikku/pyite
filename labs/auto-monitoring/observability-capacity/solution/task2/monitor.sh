# Task 2: a stepped load from monitor to r3's loopback, across r1–r3: four 45-second steps, then a short burst
for b in 3M 6M 9M 12M; do
  echo "$(date +%T) step $b"; iperf3 -c 10.255.0.3 -b $b -t 45 -f m | grep sender
done
echo "$(date +%T) burst 18M"; iperf3 -c 10.255.0.3 -b 18M -t 10 -f m | grep sender
sleep 10
prom 'max_over_time(instance_device:node_network_transmit_bits:rate30s{router="r1",device="eth2"}[10m])'
