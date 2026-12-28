# dns-sets' line named the whole example domain, so every name under it, news.example too, went into the
# SaaS set and out of the branch past head office's web filter. The line is back to the SaaS names; the
# address it wrongly added is taken out of the set, and the news site's running flows are cleared.
echo 'nftset=/video.example/payroll.example/docs.example/4#inet#steer#saas_v4' > /etc/dns-sets.conf
nft delete element inet steer saas_v4 '{ 192.0.2.53 }' 2>/dev/null
conntrack -D -d 192.0.2.53 >/dev/null 2>&1
true
