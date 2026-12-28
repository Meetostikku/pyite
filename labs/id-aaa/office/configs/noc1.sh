# noc1: the network team's workstation. try-login logs in to a device the way a person at a terminal would.
ip link set eth1 mtu 1500
ip addr add 10.60.0.20/24 dev eth1
ip route replace default via 10.60.0.1 dev eth1
# try-login USER PASSWORD HOST [COMMAND]: one SSH password login, for the Tests panel and the checks
# (in a terminal, type: ssh USER@HOST). COMMAND "-": the commands come from standard input, one per line, as if
# typed at the device's prompt.
cat > /usr/local/bin/try-login <<'SH'
#!/bin/bash
user=$1; pass=$2; host=$3; shift 3
askpass=$(mktemp /run/try-login.XXXXXX)
printf '#!/bin/sh\necho "%s"\n' "$pass" > "$askpass"; chmod 700 "$askpass"
tty=-n; [ $# -eq 0 ] && set -- "show version"; [ "$1" = - ] && { tty=-T; shift; }
SSH_ASKPASS=$askpass SSH_ASKPASS_REQUIRE=force DISPLAY=none timeout 60 \
  ssh $tty -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o PubkeyAuthentication=no \
      -o NumberOfPasswordPrompts=1 -o PreferredAuthentications=password,keyboard-interactive \
      "$user@$host" ${1+"$@"} 2>&1 | grep -vE '^[.:]|^shell-init: '
rm -f "$askpass"
exit 0
SH
chmod +x /usr/local/bin/try-login
# tacacs-probe SERVER KEY USER COMMAND...: one TACACS+ authorization request for a command, as a device that
# authorizes every command would send it (lab tool, aaa-office-tacacs Part 4)
cat > /usr/local/bin/tacacs-probe <<'PY'
#!/usr/bin/env python3
"""tacacs-probe SERVER KEY USER COMMAND...: ask a TACACS+ server (RFC 8907) whether USER may run COMMAND, the
way a device that authorizes every command does, and print the server's answer. One authorization REQUEST
(service=shell, cmd=the first word, one cmd-arg per further word, then <cr>), body obfuscated with KEY (RFC 8907
§4.5). A lab tool on noc1: noc1 plays a device; SR Linux itself authorizes per session, not per command."""
import hashlib, os, socket, struct, sys
if len(sys.argv) < 5:
    sys.exit("usage: tacacs-probe SERVER KEY USER COMMAND...")
server, key, user, words = sys.argv[1], sys.argv[2].encode(), sys.argv[3].encode(), sys.argv[4:]
VERSION, AUTHOR, SEQ = 0xC0, 2, 1
session = os.urandom(4)
def pad(n, seq):
    out, prev = b"", b""
    while len(out) < n:
        prev = hashlib.md5(session + key + bytes([VERSION, seq]) + prev).digest(); out += prev
    return out[:n]
def crypt(body, seq): return bytes(a ^ b for a, b in zip(body, pad(len(body), seq)))
args = [b"service=shell", b"cmd=" + words[0].encode()] + [b"cmd-arg=" + w.encode() for w in words[1:]] + [b"cmd-arg=<cr>"]
port, rem = b"tty1", b"10.60.0.20"
# authen_method 6 (TACACSPLUS), priv_lvl 1, authen_type 1 (ASCII), authen_service 1 (LOGIN)
body = bytes([6, 1, 1, 1, len(user), len(port), len(rem), len(args)]) + bytes(len(a) for a in args) + user + port + rem + b"".join(args)
pkt = struct.pack("!BBBB4sI", VERSION, AUTHOR, SEQ, 0, session, len(body)) + crypt(body, SEQ)
s = socket.create_connection((server, 49), timeout=5)
s.sendall(pkt)
def recv(n):
    b = b""
    while len(b) < n:
        c = s.recv(n - len(b))
        if not c: break
        b += c
    return b
try:
    h = recv(12)
except OSError:
    h = b""
if len(h) < 12:
    print(f"{server}: connection closed with no reply (is this device known to the server, with this key?)"); sys.exit(0)
ver, typ, seq, flags, sess, ln = struct.unpack("!BBBB4sI", h)
body = recv(ln)
r = body if flags & 1 else crypt(body, seq)
if len(r) < 6:
    print(f"{server}: the reply does not decode with this key (is it the key the server has for this device?)"); sys.exit(0)
status, argc, msglen, datalen = r[0], r[1], struct.unpack("!H", r[2:4])[0], struct.unpack("!H", r[4:6])[0]
lens = list(r[6:6 + argc]); p = 6 + argc
msg = r[p:p + msglen].decode(errors="replace"); p += msglen + datalen
rargs = []
for l in lens: rargs.append(r[p:p + l].decode(errors="replace")); p += l
names = {1: "PASS_ADD", 2: "PASS_REPL", 0x10: "FAIL", 0x11: "ERROR", 0x21: "FOLLOW"}
cmd = " ".join(words)
if status not in names:
    print(f"{user.decode()} '{cmd}': the reply does not decode with this key (is it the key the server has for this device?)"); sys.exit(0)
print(f"{user.decode()} '{cmd}': {names.get(status, hex(status))}" + (f" {' '.join(rargs)}" if rargs else "") + (f" ({msg})" if msg else ""))
PY
chmod 755 /usr/local/bin/tacacs-probe
# totp-code SECRET [STEPS]: the code an authenticator app shows for a Base32 secret (RFC 6238: HMAC-SHA-1,
# 30-second steps, 6 digits); STEPS shifts the time by that many steps (-1: the code before this one).
# A lab tool on noc1, which plays alice's phone (aaa-office-eap-tls Part 4)
cat > /usr/local/bin/totp-code <<'PY'
#!/usr/bin/env python3
import base64, hashlib, hmac, struct, sys, time
if len(sys.argv) < 2:
    sys.exit("usage: totp-code SECRET [STEPS]")
secret = sys.argv[1].upper()
key = base64.b32decode(secret + "=" * (-len(secret) % 8))
step = int(time.time()) // 30 + (int(sys.argv[2]) if len(sys.argv) > 2 else 0)
h = hmac.new(key, struct.pack(">Q", step), hashlib.sha1).digest()
o = h[-1] & 15
print("%06d" % ((struct.unpack(">I", h[o:o + 4])[0] & 0x7FFFFFFF) % 1000000))
PY
chmod 755 /usr/local/bin/totp-code
true
