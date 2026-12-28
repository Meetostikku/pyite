# Task 2: rsyslog's output to OpenSearch, one document per line, one index per day (the file is replaced whole)
cat > /etc/rsyslog.d/store.conf <<'CONF'
module(load="omelasticsearch")
template(name="netlogs-doc" type="list" option.jsonf="on") {
  property(outname="@timestamp" name="timereported" dateFormat="rfc3339" format="jsonf")
  property(outname="host" name="$.host" format="jsonf")
  property(outname="program" name="programname" format="jsonf")
  property(outname="severity" name="syslogseverity-text" format="jsonf")
  property(outname="message" name="$.msg" format="jsonf")
}
template(name="netlogs-index" type="string"
         string="netlogs-%timereported:::date-year%.%timereported:::date-month%.%timereported:::date-day%")
ruleset(name="to-store") {
  action(type="omelasticsearch" server="192.168.50.10" serverport="9200" usehttps="on"
         allowunsignedcerts="on" skipverifyhost="on" uid="admin" pwd=`echo $OS_PW`
         esVersion.major="8" template="netlogs-doc" searchIndex="netlogs-index" dynSearchIndex="on"
         bulkmode="on" errorfile="/var/log/opensearch-errors.json")
}
CONF
rsyslog-restart
