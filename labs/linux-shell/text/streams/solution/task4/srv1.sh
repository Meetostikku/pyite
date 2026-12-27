cd /srv/archive && [ -e "old app.log" ] && xargs -t -d '\n' gzip < /srv/archive/compress.list
true
