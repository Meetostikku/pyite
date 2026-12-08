# Isolated ports may talk only to ports that aren't isolated (the trunk to r1), never to each other
bridge link set dev eth3 isolated on
bridge link set dev eth4 isolated on
