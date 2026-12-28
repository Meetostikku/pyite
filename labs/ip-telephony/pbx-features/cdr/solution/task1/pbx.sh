# call detail records on, written by cdr_custom as one CSV line per record with the fields named here
sed -i 's/^enable=no$/enable=yes/' /etc/asterisk/cdr.conf
cat > /etc/asterisk/cdr_custom.conf <<'CONF'
[mappings]
Master.csv => ${CSV_QUOTE(${CDR(uniqueid)})},${CSV_QUOTE(${CDR(linkedid)})},${CSV_QUOTE(${CDR(src)})},${CSV_QUOTE(${CDR(dst)})},${CSV_QUOTE(${CDR(dstchannel)})},${CSV_QUOTE(${CDR(lastapp)})},${CSV_QUOTE(${CDR(start)})},${CSV_QUOTE(${CDR(answer)})},${CSV_QUOTE(${CDR(end)})},${CSV_QUOTE(${CDR(duration)})},${CSV_QUOTE(${CDR(billsec)})},${CSV_QUOTE(${CDR(disposition)})}
CONF
asterisk -rx "module reload cdr" >/dev/null
asterisk -rx "module reload cdr_custom.so" >/dev/null
