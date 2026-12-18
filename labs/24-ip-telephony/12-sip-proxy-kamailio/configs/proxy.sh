#!/bin/bash
# proxy: Kamailio as the office's SIP registrar and proxy. Phones register here; calls between phones go
# phone to phone through it; 6xx and 7xx numbers go to the Asterisk PBX at 10.0.10.10.
ip addr add 10.0.20.20/24 dev eth1; ip link set eth1 up
ip route replace default via 10.0.20.1
mkdir -p /run/kamailio /etc/kamailio
cat > /etc/kamailio/kamailio.cfg <<'CFG'
#!KAMAILIO
# PYITE: a small registrar and proxy. kamcmd changes pyite.record_route while it runs.
debug=2
log_stderror=no
log_facility=LOG_LOCAL0
children=2
listen=udp:10.0.20.20:5060
server_header="Server: PYITE-proxy"
user_agent_header="User-Agent: PYITE-proxy"

# 1: add Record-Route to INVITEs, so the dialog's later requests (ACK, BYE) come back through here
pyite.record_route = 1 desc "1: stay in the path of in-dialog requests (Record-Route); 0: drop out"

mpath="/usr/lib/kamailio/modules/"
loadmodule "kex.so"
loadmodule "corex.so"
loadmodule "tm.so"
loadmodule "sl.so"
loadmodule "rr.so"
loadmodule "pv.so"
loadmodule "maxfwd.so"
loadmodule "usrloc.so"
loadmodule "registrar.so"
loadmodule "textops.so"
loadmodule "siputils.so"
loadmodule "xlog.so"
loadmodule "ctl.so"
loadmodule "cfg_rpc.so"

modparam("usrloc", "db_mode", 0)
modparam("registrar", "max_expires", 300)
modparam("ctl", "binrpc", "unix:/run/kamailio/kamailio_ctl")

request_route {
	if (!mf_process_maxfwd_header("10")) {
		sl_send_reply("483", "Too Many Hops");
		exit;
	}
	xlog("L_INFO", "$rm $ru from $si\n");

	# requests inside a dialog (they carry a To tag): follow the Route headers, if any
	if (has_totag()) {
		if (loose_route()) {
			t_relay();
			exit;
		}
		if (is_method("ACK") && t_check_trans()) {
			t_relay();
			exit;
		}
		sl_send_reply("404", "Not here");
		exit;
	}
	if (is_method("CANCEL")) {
		if (t_check_trans()) t_relay();
		exit;
	}

	# a phone tells us where it is
	if (is_method("REGISTER")) {
		save("location");
		exit;
	}

	if (is_method("INVITE") && $sel(cfg_get.pyite.record_route) == 1) {
		record_route();
	}

	# 600-799: the PBX's services (echo test, greetings)
	if ($rU =~ "^[67][0-9][0-9]$") {
		$du = "sip:10.0.10.10:5060";
		t_relay();
		exit;
	}

	# anyone else: look the number up among the registered phones
	if (!lookup("location")) {
		sl_send_reply("404", "Not Found");
		exit;
	}
	t_relay();
}
CFG
syslogd -O /var/log/kamailio.log 2>/dev/null || true
kamailio -f /etc/kamailio/kamailio.cfg -u root -g root </dev/null >/var/log/kamailio-start.log 2>&1
