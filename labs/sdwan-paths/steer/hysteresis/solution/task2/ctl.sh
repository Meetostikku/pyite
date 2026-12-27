# return limits and a hold time for voice (the workbook's Task 2), published; then 40 s, so that one of
# flaky's loss phases moves voice off the private WAN under the new rules
cat > /etc/sdwan/intent.yaml <<'EOF'
# sdwan-ctl's intent: what the overlay should be. sdwan-ctl turns it into every edge's configuration.
# Edit it, look at the result with `sdwan-ctl render <site>`, then `sdwan-ctl publish`.
topology: hub-spoke    # hub-spoke | full-mesh | regional
transports:            # the WAN services the sites can use
  mpls: {}             # the private line
  inet: {}             # broadband Internet
sites:
  # index: the site's number in tunnel addresses and ports. as: its BGP AS number.
  # wan: its address on each transport.
  hq:
    {index: 0, as: 65100, role: hub, router_id: 10.0.0.1, lan: 10.0.0.0/24,
     wan: {mpls: 172.16.0.2, inet: 198.51.100.2}}
  br1:
    {index: 1, as: 65101, router_id: 10.1.0.1, lan: 10.1.0.0/24,
     wan: {mpls: 172.16.1.2, inet: 203.0.113.2}}
probe: {every: 0.1, window: 10}   # ten STAMP test packets a second per tunnel and class mark; judge the last 10 s
classes:               # traffic classes, in order: each gets the first path in `prefer` that meets `leave`
  voice:
    match: {udp: 4000-4999}       # the softphones' media (RTP) and the voice-like iperf3 stream
    dscp: 46                      # marked EF at the edge; its probes carry EF too
    prefer: [mpls, inet]
    leave: {delay: 150, jitter: 40, loss: 1}    # one-way ms, ms, %
    return: {loss: 0}             # come back only to a path that loses nothing...
    hold: 30                      # ...for 30 s in a row
  bulk:
    match: {tcp: 5201}            # iperf3 transfers
    prefer: [inet, mpls]
    leave: {loss: 5}
EOF
sdwan-ctl publish
sleep 40
