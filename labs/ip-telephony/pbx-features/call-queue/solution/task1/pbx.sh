# a music-on-hold class: the recordings in Asterisk's moh directory (/var/lib/asterisk/moh), played in turn
cat > /etc/asterisk/musiconhold.conf <<'CONF'
[default]
mode=files
directory=moh
CONF
asterisk -rx "moh reload" >/dev/null
