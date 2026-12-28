# dc1: the first domain controller. Nothing is set up yet: lab ad-domain-provision makes the domain here.
# lab plumbing: this node's own name files. Active Directory finds its domain controllers through DNS, so names
# come from the DCs' zone ad.harbor.test, not from PYITE's name list (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'dc1\n' > /etc/hostname; hostname dc1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.40.0.11\tdc1.ad.harbor.test dc1\n' > /etc/hosts
printf 'nameserver 10.40.0.11\nsearch ad.harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.40.0.11/24 dev eth1
# a DC is its own name server: once the domain exists, dc1 answers for ad.harbor.test (Samba wiki, Setting up Samba as an AD DC)
# lab plumbing: root on each DC may copy files from the other over SSH (scp, rsync), with one key pair made for
# this lab only. The Samba wiki copies idmap.ldb and SYSVOL from DC to DC this way (lab ad-domain-second-dc, Part 5).
mkdir -p /root/.ssh; chmod 700 /root/.ssh
cat > /root/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACA7rPw94qx5CjkkRC03rXmbn6KOBkBJExHtzhGlOBHdbAAAAKCwfHHZsHxx
2QAAAAtzc2gtZWQyNTUxOQAAACA7rPw94qx5CjkkRC03rXmbn6KOBkBJExHtzhGlOBHdbA
AAAECik8VWFSfCGEJdJ2RQNlcG4uPcA5ZgFpPNG0rcUZOaqzus/D3irHkKOSRELTeteZuf
oo4GQEkTEe3OEaU4Ed1sAAAAHXJvb3RAZGMgKEhhcmJvciBsYWIgdGVzdCBrZXkp
-----END OPENSSH PRIVATE KEY-----
KEY
chmod 600 /root/.ssh/id_ed25519
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDus/D3irHkKOSRELTeteZufoo4GQEkTEe3OEaU4Ed1s root@dc (Harbor lab test key)' > /root/.ssh/id_ed25519.pub
cp /root/.ssh/id_ed25519.pub /root/.ssh/authorized_keys; chmod 600 /root/.ssh/authorized_keys
printf 'Host dc1.ad.harbor.test dc2.ad.harbor.test\n    StrictHostKeyChecking accept-new\n' > /root/.ssh/config
ssh-keygen -A >/dev/null 2>&1; systemctl enable --now ssh >/dev/null 2>&1
