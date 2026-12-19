# client: a customer on the internet. It has two tools of ours that speak to the shop through waf:
#   shop-browse            one customer's visit: 30 requests, browse, log in, review, buy
#   shop-replay [FILE]     replay a recorded day of normal traffic (/root/corpus/normal-day.txt, 500
#                          requests) and print how many the WAF blocked; --blocked lists them
# Both send to http://waf by default; give --target http://shop to go around the WAF.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1
ip link set eth1 mtu 1500
ip addr add 198.51.100.10/24 dev eth1
ip route add default via 198.51.100.1
mkdir -p /opt/shopclient /root/corpus
cat > /opt/shopclient/shopclient.py <<'PY'
"""Send normal shop traffic (ours): one visit, or a recorded day. Lines are METHOD<TAB>PATH[<TAB>FORM-BODY]."""
import argparse, sys, time, urllib.error, urllib.request

VISIT = [
    "GET\t/", "GET\t/products", "GET\t/static/style.css", "GET\t/products/3", "GET\t/search?q=desk+lamp",
    "GET\t/products/7", "GET\t/search?q=warm+white+bulb", "GET\t/products/12", "GET\t/login",
    "POST\t/login\tuser=alice&pass=wonderland", "GET\t/account", "GET\t/orders/1",
    "GET\t/products/7/reviews", "POST\t/review\tproduct=7&text=Lovely+light+for+reading%2C+five+stars",
    "GET\t/cart", "POST\t/cart\tproduct=7&qty=1", "POST\t/cart\tproduct=12&qty=2", "GET\t/cart",
    "GET\t/ping?host=warehouse.pyite.lab", "POST\t/stock\turl=http%3A%2F%2Fwh1%3A8080%2Fstock%2F7",
    "GET\t/checkout", "POST\t/checkout\tname=Alice+Liddell&address=1+Rabbit+Hole%2C+Oxford&note=Leave+with+a+neighbour",
    "GET\t/orders", "GET\t/orders/1", "GET\t/download?f=catalogue-2026.pdf", "GET\t/static/logo.png",
    "GET\t/search?q=lamp+shade+30cm", "GET\t/products/3", "GET\t/help/delivery", "POST\t/logout",
]


def send(target, line, timeout=3):
    parts = line.rstrip("\n").split("\t")
    method, path = parts[0], parts[1]
    data = parts[2].encode() if len(parts) > 2 else None
    req = urllib.request.Request(target + path, data=data, method=method, headers={"User-Agent": "Mozilla/5.0 (shop customer)"})
    if data is not None:
        req.add_header("Content-Type", "application/x-www-form-urlencoded")
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status
    except urllib.error.HTTPError as e:
        return e.code
    except Exception:
        return 0


def run(target, lines, show_blocked):
    counts = {"passed": 0, "blocked": 0, "failed": 0}
    for i, line in enumerate(lines, 1):
        code = send(target, line)
        kind = "blocked" if code == 403 else "passed" if 200 <= code < 500 else "failed"
        counts[kind] += 1
        if show_blocked and kind != "passed":
            print(f"{code} line {i}: {line.rstrip()}")
        time.sleep(0.01)  # at most about 100 requests a second (ICD 8.6)
    print(f"{len(lines)} requests: {counts['passed']} passed, {counts['blocked']} blocked (403), {counts['failed']} failed")


ap = argparse.ArgumentParser()
ap.add_argument("what", choices=["browse", "replay"])
ap.add_argument("file", nargs="?", default="/root/corpus/normal-day.txt")
ap.add_argument("--target", default="http://waf")
ap.add_argument("--blocked", action="store_true", help="list the requests that were blocked or failed")
a = ap.parse_args()
lines = VISIT if a.what == "browse" else [l for l in open(a.file) if l.strip() and not l.startswith("#")]
run(a.target.rstrip("/"), lines, a.blocked or a.what == "browse")
PY
printf '#!/bin/sh\nexec python3 /opt/shopclient/shopclient.py browse "$@"\n' > /usr/local/bin/shop-browse
printf '#!/bin/sh\nexec python3 /opt/shopclient/shopclient.py replay "$@"\n' > /usr/local/bin/shop-replay
chmod +x /usr/local/bin/shop-browse /usr/local/bin/shop-replay

# A recorded day of normal traffic for websec-waf-tuning: 500 requests from real-looking customers, made
# the same way on every start (a fixed seed), so every learner counts the same false positives.
cat > /opt/shopclient/make-corpus.py <<'PY'
"""Write one day of normal shop traffic (ours): 500 requests, no attacks, the same file on every run."""
import random, urllib.parse

r = random.Random(2026)
q = lambda s: urllib.parse.quote_plus(s)
SEARCH = ["desk lamp", "reading lamp", "lamp shade 30cm", "bulb e27", "LED strip 5m", "warm white", "black & white lamp",
          "kids' night light", "plug-in timer", "garden lights", "O'Brien floor lamp", "replacement cable 2m",
          "dimmer switch", "lamp -- spare parts", "brass 1920s style", "lamp for 2 or 3 people's desks", "union jack lampshade",
          "select a gift", "100% wool shade", "bulb 60W equivalent"]
REVIEWS = ["Lovely light for reading, five stars", "Great for O'Brien's Sunday roast -- 1 OR 2 servings of light!",
           "My <b>favourite</b> lamp so far", "Bought it for my mother-in-law; she loves it -- 5 stars",
           "Rated 10/10 -- 1 OR 2 lamps per room is plenty", "Arrived in 2 days. The box was a bit damaged but the lamp is fine.",
           "Love it!!! Order #1001 -- would buy again", "Doesn't flicker, unlike the old one ;-)",
           "Use 'warm' not 'cool' white in a bedroom", "It's bright & it's cheap: what more do you want?",
           "Works with my smart plug (set it to 7am-11pm)", "Shade is 30cm x 20cm; bulb not included",
           "Great value for money ;-)", "I'd give it 4/5: the switch is stiff", "Perfect for the kids' room",
           "The colour is more grey than black -- still nice", "Five stars from Siobhán & Pádraig",
           "Please make a 2-pack, I'd buy 2 or 3", "Exactly as described.", "Not bright enough for a workshop, fine for a lounge"]
NAMES = ["Alice Liddell", "Bob Builder", "Mary O'Neil", "Seán Ó Briain", "Zoë D'Arcy", "Carol Smith-Jones", "Dave"]
ADDRS = ["1 Rabbit Hole, Oxford", "12 O'Connell St; Flat 3", "Unit 4, 22-24 Mill Lane", "The Old Rectory, Church Rd",
         "Apt. #5, 1 High St", "PO Box 17", "3/1 Albert Road"]
NOTES = ["Leave with a neighbour", "Ring the bell twice", "Gate code 1234#; ring twice", "Please don't bend the box",
         "If out, leave in the shed -- it's unlocked", "Gift: 'Happy birthday, Dad'", "", "Back door, please",
         "Fish & chips shop next door; drop off at the back door"]
USERS = [("alice", "wonderland"), ("bob", "builder"), ("carol", "C0rrect-Horse;Battery"), ("dave", "letmein2026")]


def line():
    x = r.random()
    if x < 0.40:
        return "GET\t" + r.choice(["/", "/products", "/static/style.css", "/static/logo.png", "/help/delivery", "/cart"]
                                   + [f"/products/{n}" for n in range(1, 13)])
    if x < 0.55:
        return "GET\t/search?q=" + q(r.choice(SEARCH))
    if x < 0.65:
        u, p = r.choice(USERS)
        return f"POST\t/login\tuser={q(u)}&pass={q(p)}"
    if x < 0.75:
        return f"POST\t/review\tproduct={r.randint(1, 12)}&text={q(r.choice(REVIEWS))}"
    if x < 0.83:
        return f"POST\t/checkout\tname={q(r.choice(NAMES))}&address={q(r.choice(ADDRS))}&note={q(r.choice(NOTES))}"
    if x < 0.88:
        return "GET\t/ping?host=" + r.choice(["warehouse.pyite.lab", "wh1", "wh1.pyite.lab"])
    if x < 0.92:
        return "GET\t/download?f=" + r.choice(["catalogue-2026.pdf", "manual-lamp-7.pdf", "returns-form.pdf"])
    if x < 0.96:
        return "POST\t/stock\turl=" + q(f"http://wh1:8080/stock/{r.randint(1, 12)}")
    return f"GET\t/orders/{r.randint(1, 4)}"


print("# one day of normal traffic to the shop: METHOD<TAB>PATH[<TAB>FORM-BODY], 500 requests, no attacks")
for _ in range(500):
    print(line())
PY
python3 /opt/shopclient/make-corpus.py > /root/corpus/normal-day.txt
