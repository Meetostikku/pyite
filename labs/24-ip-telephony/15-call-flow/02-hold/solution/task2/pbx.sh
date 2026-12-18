# a music-on-hold class: Asterisk's own recordings in its moh directory, played to a held caller
cat > /etc/asterisk/musiconhold.conf <<'CONF'
[default]
mode=files
directory=moh
CONF
asterisk -rx "moh reload"
