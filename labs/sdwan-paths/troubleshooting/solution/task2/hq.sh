# hq's agent was stopped: start it again (first wait until the lab's own maintenance has stopped it)
for i in $(seq 50); do sdwan-agent status | grep -q "agent: stopped" && break; sleep 2; done
sdwan-agent start
