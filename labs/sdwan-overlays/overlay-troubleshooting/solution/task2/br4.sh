# br4's bootstrap file had the controller CA's fingerprint with two characters swapped, so the agent
# stopped before sending its token. Correct it, enroll with the token IT issued, and start the agent.
sed -i 's/"ca_fingerprint": "[0-9a-f]*"/"ca_fingerprint": "8b05665ed33de4565878a5e1770309593eec18bbda9223c48e0b88216f7d48d9"/' /etc/sdwan/agent.json
[ -f /etc/sdwan/device.json ] || sdwan-agent enroll tshoot-br4-5e17
sdwan-agent start
true
