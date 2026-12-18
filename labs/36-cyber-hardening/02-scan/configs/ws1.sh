# ws1: the administrators' workstation. root here holds the lab's test key that srv1 trusts for root and alice.
ip link set eth1 mtu 1500
ip addr add 192.168.1.20/24 dev eth1 2>/dev/null
mkdir -p /root/.ssh && chmod 700 /root/.ssh
cat > /root/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACA2duk6Wo7AIjvyz+6UyKJBu4ZJoWio/IKDDxmACx7tvgAAAKB81OqifNTq
ogAAAAtzc2gtZWQyNTUxOQAAACA2duk6Wo7AIjvyz+6UyKJBu4ZJoWio/IKDDxmACx7tvg
AAAEAaQdk0MbiD51k+9PMwhe7O8qIR4DTNheUmIpqvkSRG0jZ26TpajsAiO/LP7pTIokG7
hkmhaKj8goMPGYALHu2+AAAAF3Jvb3RAd3MxIChsYWIgdGVzdCBrZXkpAQIDBAUG
-----END OPENSSH PRIVATE KEY-----
KEY
chmod 600 /root/.ssh/id_ed25519
printf 'Host srv1 192.168.1.10\n  StrictHostKeyChecking accept-new\n  BatchMode yes\n  ConnectTimeout 5\n' > /root/.ssh/config
true
