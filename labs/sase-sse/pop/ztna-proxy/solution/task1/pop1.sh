# Task 1: the proxy's way to the HR application: an overlay identity for pop1's access proxy (attribute proxies),
# a Dial policy that lets proxies use hr-app, and a tunneler in proxy mode on pop1's own loopback, port 8090
mkdir -p /etc/ziti && cd /etc/ziti
ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y >/dev/null
ziti edge list service-policies 'name="hr-dial-proxy"' | grep -q hr-dial-proxy || \
  ziti edge create service-policy hr-dial-proxy Dial --service-roles '#hr' --identity-roles '#proxies'
if [ ! -f pop1-proxy.json ]; then
  ziti edge list identities 'name="pop1-proxy"' | grep -q pop1-proxy || \
    ziti edge create identity pop1-proxy -a proxies -o pop1-proxy.jwt
  ziti edge enroll pop1-proxy.jwt -o pop1-proxy.json
fi
systemctl is-active --quiet ziti-proxy || \
  systemd-run --unit=ziti-proxy ziti tunnel proxy -i /etc/ziti/pop1-proxy.json hr-app:8090
# the tunneler listens on every address of pop1: only pop1 itself (the proxy) may use port 8090
nft -f - <<'NFT'
table inet hr_proxy_port
delete table inet hr_proxy_port
table inet hr_proxy_port {
  chain input {
    type filter hook input priority filter; policy accept;
    iifname != "lo" tcp dport 8090 drop
  }
}
NFT
