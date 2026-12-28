# Task 5: alice locks herself out (four wrong passwords from dave's shell, typed by a small Python program
# on a terminal of its own), then the help desk reads her records and unlocks her.
drv=$(cat <<'PY'
import os, pty, select, sys, time
user, cmd, answers = sys.argv[1], sys.argv[2], [a.encode() + b"\n" for a in sys.argv[3:]]
pid, fd = pty.fork()
if pid == 0:
    os.execvp("runuser", ["runuser", "-u", user, "--", "sh", "-c", cmd])
buf, pos, sent, end = b"", 0, 0, time.time() + 25
while time.time() < end:
    r = select.select([fd], [], [], 0.5)[0]
    if not r:
        continue
    try:
        data = os.read(fd, 1024)
    except OSError:
        break
    if not data:
        break
    buf += data
    if buf[pos:].rstrip().endswith(b":"):
        if sent == len(answers):
            break
        os.write(fd, answers[sent])
        sent += 1
        pos = len(buf)
try:
    os.kill(pid, 9)
except ProcessLookupError:
    pass
print(buf.decode(errors="replace").replace("\r", ""))
PY
)
for i in 1 2 3 4; do
  python3 -c "$drv" dave "su - alice -c true" not-her-password </dev/null >/dev/null
done
faillock --user alice
faillock --user alice --reset
