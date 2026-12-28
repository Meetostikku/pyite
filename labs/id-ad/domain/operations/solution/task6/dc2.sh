# dc2's Samba, running since before dc1 was built again, can't bind to the new dc1 for replication
# (WERR_GEN_FAILURE, "Failed to bind" in its log); after a restart of Samba on dc2 the pulls work (#1940)
B=DC=ad,DC=harbor,DC=test
p() {
  ok=1
  for nc in "CN=Configuration,$B" "CN=Schema,CN=Configuration,$B" "DC=DomainDnsZones,$B" "DC=ForestDnsZones,$B" "$B"; do
    samba-tool drs replicate dc2.ad.harbor.test dc1.ad.harbor.test "$nc" --use-kerberos=required </dev/null >/dev/null 2>&1 || ok=0
  done
  [ $ok = 1 ]
}
export KRB5CCNAME=FILE:/tmp/admin-repl
echo Harbor-Admin-2026 | kinit administrator >/dev/null
if ! p; then
  systemctl restart samba-ad-dc
  for i in $(seq 60); do samba-tool domain info 10.40.0.12 >/dev/null 2>&1 && break; sleep 2; done
  for i in $(seq 10); do
    p && host -t SRV _ldap._tcp.Default-First-Site-Name._sites.ad.harbor.test 10.40.0.12 2>/dev/null | grep -q dc1.ad.harbor.test && break
    sleep 5
  done
fi
kdestroy
true
