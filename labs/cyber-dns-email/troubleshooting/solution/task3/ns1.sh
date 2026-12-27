# The newsletter's own mail domain, news.pyite.lab, gets an SPF record naming the newsletter server.
# Its envelope sender (bounce@news.pyite.lab) then passes SPF, aligned with its From (news@news.pyite.lab),
# so DMARC passes under pyite.lab's p=reject, which still covers the subdomain.
nsupdate -l <<'NS'
zone pyite.lab
update delete news.pyite.lab. TXT
update add news.pyite.lab. 30 TXT "v=spf1 a:news.pyite.lab -all"
send
NS
