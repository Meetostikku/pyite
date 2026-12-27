# app1: the web shop's application server. All personal data on it is fake: SSNs in the 900 area (never
# issued by the SSA) with middle digits outside the ITIN ranges, 555-01xx phone numbers (reserved by NANPA
# as fictitious), example.com mail addresses (RFC 2606), and payment providers' published test card numbers.
ip link set eth1 mtu 1500
ip addr add 192.168.40.10/24 dev eth1

# staff: hrclerk works in HR; alice runs the shop's web site
getent group hr >/dev/null || groupadd hr
for u in alice hrclerk; do id "$u" >/dev/null 2>&1 || useradd -m -s /bin/bash "$u"; done
usermod -aG hr hrclerk

# luhn: print the input lines that are 13-19 digit strings passing the Luhn check (ISO/IEC 7812-1)
cat > /usr/local/bin/luhn <<'PY'
#!/usr/bin/env python3
"""luhn: read one number per line, print those that are 13-19 digits and pass the Luhn check."""
import sys
def ok(s):
    d = [int(c) for c in reversed(s)]
    return (sum(d[0::2]) + sum(sum(divmod(2 * x, 10)) for x in d[1::2])) % 10 == 0
for line in sys.stdin:
    s = line.strip()
    if s.isdigit() and 13 <= len(s) <= 19 and ok(s):
        print(s)
PY
chmod 755 /usr/local/bin/luhn

# the shop's order service: logs every order to /var/log/shop/app.log, opening the file for each line
mkdir -p /etc/shop /var/log/shop /srv/hr /srv/shop /srv/backup
cat > /etc/shop/shop.conf <<'CONF'
[logging]
# how card numbers appear in /var/log/shop/app.log: full, last4 or none
# (set to full while debugging the payment integration, March 2025)
log_card_numbers = full
CONF
cat > /usr/local/bin/shop-app <<'PY'
#!/usr/bin/env python3
"""shop-app: the lab's toy order service on TCP 8080. POST /order with email, pan and amount."""
import configparser, datetime, http.server, random, urllib.parse
c = configparser.ConfigParser(); c.read("/etc/shop/shop.conf")
MODE = c.get("logging", "log_card_numbers", fallback="full")   # read once, at start
DECLINE = "4000000000000002"                                    # the provider's "always declined" test card
def luhn_ok(s):
    d = [int(x) for x in reversed(s)]
    return (sum(d[0::2]) + sum(sum(divmod(2 * x, 10)) for x in d[1::2])) % 10 == 0
def order_id():                     # 16 digits, never a valid Luhn number
    while True:
        n = str(random.randint(10**15, 10**16 - 1))
        if not luhn_ok(n):
            return n
def show(pan):
    return pan if MODE == "full" else ("*" * (len(pan) - 4) + pan[-4:] if MODE == "last4" else "[removed]")
def log(line):
    t = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")
    with open("/var/log/shop/app.log", "a") as f:
        f.write(f"{t} {line}\n")
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        f = {k: v[0] for k, v in urllib.parse.parse_qs(self.rfile.read(n).decode()).items()}
        o, pan = order_id(), f.get("pan", "")
        if pan == DECLINE:
            log(f"WARN payment declined card {show(pan)} order={o}"); msg = f"order {o} declined\n"
        else:
            log(f"INFO order={o} email={f.get('email','')} card={show(pan)} amount={f.get('amount','')}")
            msg = f"order {o} accepted\n"
        self.send_response(200); self.end_headers(); self.wfile.write(msg.encode())
    def log_message(self, *a):
        pass
http.server.ThreadingHTTPServer(("", 8080), H).serve_forever()
PY
chmod 755 /usr/local/bin/shop-app

# last month's log, from before this lab starts
python3 - <<'PY'
import random
random.seed(7)
def luhn_ok(s):
    d = [int(x) for x in reversed(s)]
    return (sum(d[0::2]) + sum(sum(divmod(2 * x, 10)) for x in d[1::2])) % 10 == 0
def oid():
    while True:
        n = str(random.randint(10**15, 10**16 - 1))
        if not luhn_ok(n): return n
mail = ["dana.ortiz", "lee.park", "sam.okafor", "robin.hale", "kim.novak", "jo.marsh"]
cards = ["4111111111111111", "5555555555554444", "378282246310005", "4242424242424242"]
with open("/var/log/shop/app.log", "w") as f:
    for i in range(40):
        t = f"2026-11-{1 + i // 2:02d}T{9 + i % 8:02d}:{(7 * i) % 60:02d}:00+00:00"
        if i % 13 == 5:
            f.write(f"{t} WARN payment declined card 4000000000000002 order={oid()}\n")
        else:
            f.write(f"{t} INFO order={oid()} email={random.choice(mail)}@example.com card={random.choice(cards)} amount={random.randint(5, 90)}.{random.choice(['00','50','99'])}\n")
with open("/srv/shop/orders-2026-11.csv", "w") as f:
    f.write("order_id,date,items,total\n")
    for i in range(12):
        f.write(f"{oid()},2026-11-{1 + 2 * i:02d},{random.randint(1, 4)},{random.randint(5, 90)}.50\n")
PY

# HR's export for the payroll provider, left on the server, readable by everyone
cat > /srv/hr/staff-export-2026-11.csv <<'CSV'
employee_id,name,email,phone,date_of_birth,ssn
E1001,Dana Ortiz,dana.ortiz@example.com,(206) 555-0142,1988-04-12,900-12-3456
E1002,Lee Park,lee.park@example.com,(206) 555-0117,1979-09-30,900-13-4567
E1003,Sam Okafor,sam.okafor@example.com,(206) 555-0163,1995-01-21,900-14-5678
E1004,Robin Hale,robin.hale@example.com,(206) 555-0108,1983-07-04,900-15-6789
E1005,Kim Novak,kim.novak@example.com,(206) 555-0181,1991-11-18,900-16-7890
CSV
chmod 644 /srv/hr/staff-export-2026-11.csv
cat > /srv/shop/price-list.csv <<'CSV'
sku,description,price
TEA-001,Green tea 100 g,6.50
TEA-002,Black tea 250 g,9.00
MUG-010,Mug 350 ml,12.00
CSV

# a backup of the customer list from the old system, retired in March 2025
mkdir -p /tmp/crm
cat > /tmp/crm/customers.csv <<'CSV'
customer,email,phone,last_order
Jo Marsh,jo.marsh@example.com,(425) 555-0131,2025-02-27
Ari Bell,ari.bell@example.com,(425) 555-0174,2025-03-02
Pat Quinn,pat.quinn@example.com,(425) 555-0109,2025-03-14
CSV
tar -czf /srv/backup/old-crm-2025-03.tar.gz -C /tmp crm && rm -rf /tmp/crm
touch -d 2025-03-31 /srv/backup/old-crm-2025-03.tar.gz

cat > /etc/systemd/system/shop.service <<'UNIT'
[Unit]
Description=Web shop order service (lab)
[Service]
ExecStart=/usr/local/bin/shop-app
Restart=always
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now shop >/dev/null 2>&1
true
