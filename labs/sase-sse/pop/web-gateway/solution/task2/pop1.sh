# Task 2: the proxy auto-configuration (PAC) file, served by the PoP's web server
cat > /var/www/pop/proxy.pac <<'PAC'
function FindProxyForURL(url, host) {
  // the company's own networks and plain host names: straight there, never through the PoP
  if (isPlainHostName(host) || isInNet(dnsResolve(host), "10.0.0.0", "255.0.0.0"))
    return "DIRECT";
  // everything else through the near PoP; if it doesn't answer, through the far one
  return "PROXY pop1:3128; PROXY pop2:3128";
}
PAC
