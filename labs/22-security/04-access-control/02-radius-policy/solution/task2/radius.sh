# Ask sw1 to end alice's session on pc1's MAC address (RFC 5176 Disconnect-Request)
echo 'User-Name = "alice", Calling-Station-Id = "02-00-00-00-00-10"' | radclient -x 192.168.10.2:3799 disconnect lab-das-secret
