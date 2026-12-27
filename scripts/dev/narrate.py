#!/usr/bin/env python3
"""Pre-render a lab's Play narration (ICD §6.5) with a local open-source voice (Kokoro), for the narrated videos.

    scripts/dev/narrate.py LAB-DIR [--voice am_michael] [--vm-root /pyite]
    scripts/dev/narrate.py --say "text" --voice am_adam --out DIR   # one clip, for trials
    scripts/dev/narrate.py --spoken "text"               # print what the voice will be given

Each ```play step with a `say:` line becomes one clip, and so does each text a big lab's `video:` chapters speak
(video_says). The text goes through a pronunciation pass
(addresses, router IDs, MACs, glossary acronyms, command names; captions keep the original text),
then Kokoro-82M (Apache-2.0) renders it offline in one voice (am_michael; the videos' animations are
timed to it). By default Kokoro runs natively here (faster than Docker in the VM: 0.24 s per second of
audio against 0.32 on an M3 Max, Dec 20), from ~/.cache/pyite-tts: a Python 3.12 venv with the exact pins of
scripts/dev/tts/requirements.lock and the model files copied out of the pyite/tts image, their sha256
checked against its Dockerfile (--native-setup; nothing is downloaded but the pinned packages). --vm
renders in the pyite/tts image in the VM instead. Clips are named by a hash of the voice and the spoken
text; narration.json maps each step's `say:` text → clip, so a re-run renders only the steps whose text
changed. Output: <run-dir>/narration/<lab-id>/ (native, default the checkout's .run; give the Mac test
server's <state>/run to record with replay) or <vm-root>/.run/narration/<lab-id>/ in the VM (--vm). The UI
serves it at /api/labs/<id>/narration (labctl/ui/play.js plays a clip when a step has one and shows
captions only otherwise). A dev tool only: nothing here runs while a learner uses PYITE.

Set up once: scripts/dev/narrate.py --native-setup (or, for --vm, --build the image)
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import shlex
import subprocess
import sys
from pathlib import Path

import yaml

REPO = Path(__file__).resolve().parents[2]
IMAGE = "pyite/tts:pilot"
VM = ["limactl", "shell", "pyite", "--"]
LEXICON = Path(__file__).with_name("narrate-lexicon.yaml")
# A render starts no lab, so it doesn't take the VM's heavy lab lock (/tmp/pyite-linux-heavy.lock, which
# record-lab.mjs holds); its own lock runs one render at a time.
TTS_LOCK = "/tmp/pyite-tts.lock"

ONES = "zero one two three four five six seven eight nine".split()
TEENS = "ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split()
TENS = "_ _ twenty thirty forty fifty sixty seventy eighty ninety".split()


def words(n: int) -> str:
    """0..999 as words, the way network people read an octet: 255 → two fifty-five, 101 → one oh one."""
    if n < 10:
        return ONES[n]
    if n < 20:
        return TEENS[n - 10]
    if n < 100:
        return TENS[n // 10] + ("" if n % 10 == 0 else "-" + ONES[n % 10])
    h, r = divmod(n, 100)
    if r == 0:
        return f"{ONES[h]} hundred"
    return f"{ONES[h]} {'oh ' + ONES[r] if r < 10 else words(r)}"


def year_style(n: str) -> str:
    """A four-digit RFC number read in pairs: 2328 → twenty-three twenty-eight, 4271 → forty-two seventy-one."""
    a, b = int(n[:2]), int(n[2:])
    return f"{words(a)} {('oh ' + ONES[b]) if 0 < b < 10 else ('hundred' if b == 0 else words(b))}"


# The letter A said on its own: Kokoro's espeak reads a lone "A" before another word as the article ("L S A per
# LAN" came out "el es uh"), while "eigh" is always the letter's name (eɪ).
LETTER_A = "eigh"


def letters(s: str) -> str:
    return " ".join(LETTER_A if c == "A" else c for c in s)


def load_lexicon():
    lex = yaml.safe_load(LEXICON.read_text()) or {}
    gloss = yaml.safe_load((REPO / "labctl/ui/glossary.yaml").read_text()) or {}
    # Glossary acronyms are spelled letter by letter unless the lexicon says how to say them.
    acr = {k for k in gloss if re.fullmatch(r"[A-Z][A-Z0-9]{1,6}s?", str(k)) and not str(k).isdigit()}
    return lex.get("say", {}), lex.get("words", {}), acr


SAY, WORDS, ACRONYMS = load_lexicon()


def spoken(text: str) -> str:
    """The pronunciation pass: what the TTS engine is given for one caption text."""
    t = text.replace("`", "⁣")  # keep code spans findable, then drop the marks at the end

    # Code spans: commands and names, read word by word with known acronyms spelled (show ip ospf neighbor).
    def code(m):
        inner = m.group(1)
        out = []
        for w in re.split(r"(\s+)", inner):
            lw = w.lower()
            if lw in WORDS:
                out.append(WORDS[lw])
            elif w.upper() in ACRONYMS and w.isalpha() and len(w) <= 5:
                out.append(letters(w.upper()))
            else:
                out.append(w)
        return "".join(out)
    t = re.sub("⁣([^⁣]*)⁣", code, t)

    # MAC addresses: pair by pair, hex letters as capitals.
    def mac(m):
        return ", ".join(" ".join(ONES[int(c)] if c.isdigit() else c.upper() for c in pair) for pair in m.group(0).split(":"))
    t = re.sub(r"\b(?:[0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}\b", mac, t)

    # IEEE 802 standards, as engineers say them (#1378): 802.1Q → eight oh two dot one Q, 802.3ad → … three eigh D.
    def ieee(m):
        n = int(m.group(1))
        num = ONES[n] if n < 10 else TEENS[n - 10] if n < 20 else m.group(1)
        return f"eight oh two dot {num}" + (" " + letters(m.group(2).upper()) if m.group(2) else "")
    t = re.sub(r"\b802\.(\d{1,2})([a-zA-Z]{0,3})\b", ieee, t)

    # Domain names are read with "dot" (#1384): ns1.pyite.lab → ns1 dot pyite dot lab. Kokoro drops the dots.
    t = re.sub(r"\b(?:[a-z0-9][a-z0-9-]*\.)+(?:lab|com|org|net|arpa|example|local|test|internal|io)\b",
               lambda m: m.group(0).replace(".", " dot "), t)

    # Section numbers keep "point" (§10.5 → section 10 point 5), so they go before the dotted network tokens.
    t = re.sub(r"§\s?(\d+(?:\.\d+)*)", lambda m: "section " + " point ".join(m.group(1).split(".")), t)
    # Dotted network tokens are read with "dot", never "point" (user, Dec 21); only real decimals (2.5 ms,
    # version 1.5) and section numbers keep "point". Cisco-style dotted MACs first: aabb.cc00.0100.
    def dmac(m):
        return " dot ".join(" ".join(ONES[int(c)] if c.isdigit() else c.upper() for c in g) for g in m.group(0).split("."))
    t = re.sub(r"\b[0-9a-fA-F]{4}\.[0-9a-fA-F]{4}\.[0-9a-fA-F]{4}\b", dmac, t)
    # Interface names with a subinterface or slot: ethernet-1/1.0, eth1.10, e1-1.10, ge-0/0/1.100, Gi0/1.20.
    def iface(m):
        name, rest = m.group(1), m.group(2)
        rest = re.sub(r"(\d+)", lambda d: f" {d.group(1)} ", rest)
        rest = rest.replace("/", " slash ").replace(".", " dot ").replace("-", " dash ")
        head = {"e": "E", "irb": "I R B", "lag": "lag", "br": "bridge", "lo": "lo", "system": "system"}.get(name, name)
        rest = re.sub(r"^\s*dash\s*", "", rest)   # ethernet-1/1.0 → ethernet 1 slash 1 dot 0
        return re.sub(r"\s+", " ", f"{head} {rest}").strip()
    t = re.sub(r"\b(ethernet|eth|ens|enp|eno|bond|vlan|vxlan|irb|system|lag|br|swp|lo|ge|xe|et|ae|Gi|GigabitEthernet|Te|TenGigabitEthernet|Fa|Po|e)"
               r"((?:-?\d+)(?:[-/]\d+)*(?:\.\d+))\b", iface, t)
    # IS-IS LSP IDs: r1.00-00 → R 1 dot zero zero dash zero zero; Junos routing tables: inet.0 → inet dot 0.
    t = re.sub(r"\b(r|p|pe|ce|sw|h)(\d+)\.(\d\d)(?:-(\d\d))?\b", lambda m: f"{letters(m.group(1).upper())} {m.group(2)} dot "
               + " ".join(ONES[int(c)] for c in m.group(3)) + (" dash " + " ".join(ONES[int(c)] for c in m.group(4)) if m.group(4) else ""), t)
    t = re.sub(r"\b(inet6?|mpls|bgp)\.(\d+)\b", r"\1 dot \2", t)
    # SNMP object identifiers (five or more dotted numbers): 1.3.6.1.2.1 → one dot three dot six …
    t = re.sub(r"\b\d+(?:\.\d+){4,}\b", lambda m: " dot ".join(m.group(0).split(".")), t)

    # IPv4 addresses and prefixes: octets as spoken numbers, "dot", "slash".
    def ip(m):
        s = " dot ".join(words(int(o)) for o in m.group(1).split("."))
        return s + (f" slash {words(int(m.group(2)))}" if m.group(2) else "")
    t = re.sub(r"\b(\d{1,3}(?:\.\d{1,3}){3})(?:/(\d{1,2}))?\b", ip, t)
    # Partial addresses: three octets (10.0.12), a placeholder (192.168.1.x, 10.0.x.y), or a prefix (10.1/16). A
    # two-number token (10.1) is an address only when it starts like one (10, 172, 192.168, 169.254, 127) and no
    # unit or "version" goes with it, so 2.5 ms and FRR 10.4 stay decimals.
    def octs(m):
        parts = m.group(1).split(".")
        s = " dot ".join(words(int(o)) if o.isdigit() else o.lower() for o in parts)
        pre = m.group(2) if m.re.groups >= 2 else None
        return s + (f" slash {words(int(pre))}" if pre else "")
    t = re.sub(r"\b(\d{1,3}(?:\.\d{1,3}){2}(?:\.[xyzn])?|\d{1,3}(?:\.\d{1,3})?(?:\.[xyzn]){1,3})(?:/(\d{1,2}))?(?!\w|\.\w)", octs, t)
    t = re.sub(r"\b(\d{1,3}\.\d{1,3})/(\d{1,2})\b", octs, t)
    cue = r"(?:network|networks|prefix|subnet|address|addresses|range|block|space)"
    two = r"((?:10|127|172\.(?:1[6-9]|2\d|3[01])|192\.168|169\.254)(?:\.\d{1,3})?)"
    t = re.sub(rf"(?<!\.)\b{two}\b(?![.\d])(?=\s+{cue}\b)", octs, t)   # the 10.1 network
    t = re.sub(rf"\b({cue}) {two}\b(?![.\d])", lambda m: f"{m.group(1)} " + octs(re.match(r"(.*)", m.group(2))), t)   # prefix 10.1

    t = re.sub(r"\bRFCs? (\d{4})\b", lambda m: f"R F C {year_style(m.group(1))}", t)
    t = re.sub(r"\b(\d+) ?ms\b", r"\1 milliseconds", t)
    t = re.sub(r"(?<![\w-])(\d+) ?s\b", r"\1 seconds", t)   # not tier-1s

    # Plurals and possessives of acronyms (IDs, ID's, IDs', LSAs, MACs): the singular as it is said, then a plain
    # s. Spelled ones get "'s" (I D's, read "eye-dees"), never a third letter S; word ones just add s (lans).
    def plural(m):
        base = m.group(1)
        said = SAY.get(base) or (letters(base) if base in ACRONYMS else None)
        if said is None:
            return m.group(0)
        if re.fullmatch(rf"[A-Z]|{LETTER_A}", said.split()[-1] if said.split() else ""):
            return said + "'s"
        return said + m.group(0)[len(base):]   # a word keeps its own ending: lans, radius's (#1409)
    t = re.sub(r"\b([A-Z]{2,6})(?:s'|'s|s)(?![\w'])", plural, t)
    # Whole-word replacements from the lexicon (node names, interfaces, product names, odd words).
    for k, v in sorted(SAY.items(), key=lambda kv: -len(kv[0])):
        t = re.sub(rf"(?<![\w-]){re.escape(k)}(?![\w-])", v, t)
    # Node and interface names: r1 → R 1, sw1 → S W 1, eth1 → eth 1, e1-1 → E 1 dash 1.
    t = re.sub(r"\b(r|sw|h|pe|ce)(\d+)\b", lambda m: f"{letters(m.group(1).upper())} {m.group(2)}", t)   # pe1 ≠ p1 (#1447)
    t = re.sub(r"\beth(\d+)\b", r"eth \1", t)
    t = re.sub(r"\be(\d+)-(\d+)\b", r"E \1 dash \2", t)
    # A hyphen before an acronym (Router-LSA) is a space, so the voice doesn't run the word into its first letter.
    t = re.sub(r"(?<=[a-z])-(?=[A-Z]{2,6}s?\b)", " ", t)
    # Acronyms in prose: spelled, plurals keep their s (LSAs → L S A's), mixed forms (OSPFv2) split.
    t = re.sub(r"\b([A-Z]{2,6})v(\d)\b", lambda m: f"{letters(m.group(1))} version {m.group(2)}"
               if m.group(1) in ACRONYMS or m.group(1) in ("OSPF", "IP") else m.group(0), t)
    t = re.sub(r"\b([A-Z]{2,6})(s?)\b",
               lambda m: (letters(m.group(1)) + ("'s" if m.group(2) else "")) if m.group(1) in ACRONYMS and m.group(1) not in SAY else m.group(0), t)
    t = t.replace("⁣", "").replace("→", " to ").replace("–", " to ").replace("—", ", ")
    return re.sub(r"\s+", " ", t).strip()


def play_steps(readme: Path) -> list[dict]:
    """The ```play blocks of a workbook, in order, as dicts."""
    out = []
    for m in re.finditer(r"^```play\n(.*?)^```", readme.read_text(), re.S | re.M):
        out.append(yaml.safe_load(m.group(1)) or {})
    return out


def video_says(lab_dir: Path) -> list[str]:
    """A big lab's narrated video (lab.yaml `video:`, labctl/ui/viewer-video.js): what each chapter's flows say,
    in the order the video speaks it: what you're watching, why it's interesting, each hop's story line and
    `say:`, what to watch for."""
    f = lab_dir / "lab.yaml"
    d = yaml.safe_load(f.read_text()) if f.is_file() else {}
    if not (d or {}).get("video"):
        return []
    flows = {fl.get("id"): fl for fl in d.get("flows") or []}
    out = []
    for ch in d["video"].get("chapters") or []:
        for fid in ch.get("flows") or []:
            fl = flows.get(fid) or {}
            about = fl.get("about") or {}
            out += [about.get("watching"), about.get("why")]
            story = {s.get("hop"): s.get("say") for s in fl.get("story") or []}
            for i, h in enumerate(fl.get("hops") or [], 1):
                out += [story.get(i), (h or {}).get("say")]
            out.append(about.get("watch_for"))
    return [str(t).strip() for t in out if t]


VOICE = "am_michael"   # the one Kokoro voice: the videos' animations are timed to it


def clip_name(text: str, voice: str, speed: float) -> str:
    return hashlib.sha256(f"kokoro|{voice}|{speed}|{text}".encode()).hexdigest()[:16] + ".mp3"


NATIVE = Path.home() / ".cache" / "pyite-tts"   # the native Kokoro: venv/ and voices/kokoro/
TTS_DIR = Path(__file__).with_name("tts")


def model_sums() -> dict[str, str]:
    """file name → sha256, from the pyite/tts Dockerfile's pinned ADD lines."""
    return {m.group(2): m.group(1) for m in re.finditer(r"--checksum=sha256:([0-9a-f]{64})\s*\\?\s*\n?\s*\S+/([^/\s]+)\s",
                                                        (TTS_DIR / "Dockerfile").read_text())}


def native_setup():
    """~/.cache/pyite-tts: a Python 3.12 venv with requirements.lock's pins, and the model copied out of the image."""
    py = next((p for p in ("/opt/homebrew/bin/python3.12", "/usr/local/bin/python3.12", "python3.12")
               if subprocess.run(["sh", "-c", f"command -v {p}"], capture_output=True).returncode == 0), None)
    if not py:
        sys.exit("narrate: --native-setup needs Python 3.12 (the pyite/tts image's), e.g. brew install python@3.12")
    venv = NATIVE / "venv"
    if not (venv / "bin" / "python").exists():
        subprocess.run([py, "-m", "venv", str(venv)], check=True)
    pins = [l.strip() for l in (TTS_DIR / "requirements.lock").read_text().splitlines() if "==" in l and not l.startswith("#")]
    subprocess.run([str(venv / "bin" / "pip"), "install", "-q", "--no-deps", *pins], check=True)
    subprocess.run([str(venv / "bin" / "pip"), "check"], check=True)
    voices = NATIVE / "voices" / "kokoro"
    voices.mkdir(parents=True, exist_ok=True)
    sums = model_sums()
    if not all((voices / f).is_file() for f in sums):   # copied out of the image in the VM: nothing downloaded
        sh = (f"c=$(docker create {IMAGE}) && docker cp $c:/opt/tts/voices/kokoro - ; rc=$?; docker rm $c >/dev/null; exit $rc")
        tar = subprocess.run([*VM, "sh", "-c", sh], capture_output=True, check=True).stdout
        subprocess.run(["tar", "-C", str(voices.parent), "-xf", "-"], input=tar, check=True)
    for f, want in sums.items():
        got = hashlib.sha256((voices / f).read_bytes()).hexdigest()
        if got != want:
            (voices / f).unlink()
            sys.exit(f"narrate: {f} doesn't match the image's pinned sha256; removed it, run --native-setup again")
    print(f"native Kokoro ready in {NATIVE} ({len(pins)} pinned packages, {len(sums)} model files checked)")


def render_native(jobs: list[dict], out_dir: Path) -> dict[str, float]:
    py = NATIVE / "venv" / "bin" / "python"
    if not py.exists() or not all((NATIVE / "voices" / "kokoro" / f).is_file() for f in model_sums()):
        sys.exit("narrate: native Kokoro isn't set up: run scripts/dev/narrate.py --native-setup (or use --vm)")
    out_dir.mkdir(parents=True, exist_ok=True)
    lines = "".join(json.dumps({**j, "out": str(out_dir / j["name"])}) + "\n" for j in jobs)
    r = subprocess.run([str(py), str(TTS_DIR / "speak.py")], input=lines, capture_output=True, text=True,
                       env={"PYITE_TTS_VOICES": str(NATIVE / "voices"), "PATH": "/usr/bin:/bin", "HOME": str(Path.home())})
    if r.returncode:
        sys.exit(f"narrate: the native TTS run failed:\n{r.stderr[-2000:]}")
    return {Path(d["out"]).name: d["seconds"] for d in map(json.loads, r.stdout.splitlines()) if d}


def render(jobs: list[dict], out_dir: str, native: bool = False) -> dict[str, float]:
    """Render jobs ({text, voice, speed, name}) into out_dir (native: here, else in the VM); returns name → seconds."""
    if not jobs:
        return {}
    if native:
        return render_native(jobs, Path(out_dir))
    lines = "".join(json.dumps({**j, "out": f"/out/{j['name']}"}) + "\n" for j in jobs)
    cmd = (f"mkdir -p {shlex.quote(out_dir)} && flock {TTS_LOCK} docker run --rm -i --network none --user $(id -u):$(id -g) "
           f"-v {shlex.quote(out_dir)}:/out {IMAGE}")
    r = subprocess.run([*VM, "sh", "-c", cmd], input=lines, capture_output=True, text=True)
    if r.returncode:
        sys.exit(f"narrate: the TTS run failed:\n{r.stderr[-2000:]}")
    return {Path(d["out"]).name: d["seconds"] for d in map(json.loads, r.stdout.splitlines()) if d}


def vm_read(path: str) -> str | None:
    r = subprocess.run([*VM, "cat", path], capture_output=True, text=True)
    return r.stdout if r.returncode == 0 else None


def lab_id(lab_dir: Path) -> str:
    """The lab id the UI uses, from labctl itself (a module's track can prefix it: start-here/what-a-network-is is
    start-what-a-network-is, #1230); the folder chain only if labctl can't load the lab."""
    want = lab_dir.resolve()
    try:
        sys.path.insert(0, str(REPO / "labctl"))
        from pyite import core
        for lab in core.all_labs(include_off=True):
            if Path(lab.path).resolve() in (want, want / "lab.yaml", want / "README.md"):
                return lab.id
    except Exception as e:   # noqa: BLE001: fall back, but say so
        print(f"lab id from labctl failed ({e}); using the folder chain", file=sys.stderr)
    return "-".join(want.relative_to(REPO / "labs").parts)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("lab", nargs="?", help="lab folder, e.g. labs/ospf/adjacencies/hellos")
    ap.add_argument("--speed", type=float, default=1.0)
    ap.add_argument("--vm", action="store_true", help="render in the pyite/tts image in the VM instead of natively")
    ap.add_argument("--vm-root", default="/pyite", help="with --vm: the PYITE checkout in the VM whose .run/ gets the clips")
    ap.add_argument("--run-dir", default=str(REPO / ".run"), help="native: the .run folder whose narration/ gets the clips")
    ap.add_argument("--native-setup", action="store_true", help="set up the native Kokoro in ~/.cache/pyite-tts")
    ap.add_argument("--say", help="render this one text (a trial) into --out, with --voice")
    ap.add_argument("--voice", default=VOICE, help=f"Kokoro voice (default {VOICE})")
    ap.add_argument("--out", help="VM folder for --say")
    ap.add_argument("--name", help="file name for --say")
    ap.add_argument("--spoken", help="print the pronunciation pass of this text and exit")
    ap.add_argument("--build", action="store_true", help="build the pyite/tts image in the VM")
    a = ap.parse_args()

    if a.spoken is not None:
        return print(spoken(a.spoken))
    if a.native_setup:
        return native_setup()
    native = not a.vm
    if a.build:
        ctx = Path(__file__).with_name("tts")
        tar = subprocess.run(["tar", "--no-xattrs", "-C", str(ctx), "-cf", "-", "."], capture_output=True, check=True,
                             env={"COPYFILE_DISABLE": "1", "PATH": "/usr/bin:/bin"}).stdout
        sh = ("d=$(mktemp -d) && tar -C $d -xf - 2>/dev/null && "
              f"flock {TTS_LOCK} docker build -q -t {IMAGE} $d; rc=$?; rm -rf $d; exit $rc")
        return subprocess.run([*VM, "sh", "-c", sh], input=tar, check=True)
    if a.say:
        name = a.name or clip_name(spoken(a.say), a.voice, a.speed)
        secs = render([{"voice": a.voice, "speed": a.speed, "text": spoken(a.say), "name": name}], a.out, native)
        return print(json.dumps(secs))
    if not a.lab:
        ap.error("give a lab folder, --say, --spoken or --build")

    lab_dir = Path(a.lab)
    lid = lab_id(lab_dir)
    out_dir = f"{a.run_dir}/narration/{lid}" if native else f"{a.vm_root}/.run/narration/{lid}"
    old = Path(out_dir, "narration.json")
    text = (old.read_text() if old.is_file() else None) if native else vm_read(f"{out_dir}/narration.json")
    prev = json.loads(text or "{}").get("clips") or {}
    says = [(st.get("say") or "").strip() for st in play_steps(lab_dir / "README.md")] + video_says(lab_dir)
    clips, jobs = {}, []
    for say in filter(None, says):
        text = spoken(say)
        name = clip_name(text, a.voice, a.speed)
        clips[say] = {"file": name, "spoken": text}
        if prev.get(say, {}).get("file") == name and prev[say].get("seconds"):
            clips[say]["seconds"] = prev[say]["seconds"]
        elif name not in {j["name"] for j in jobs}:
            jobs.append({"voice": a.voice, "speed": a.speed, "text": text, "name": name})
    secs = render(jobs, out_dir, native)
    for c in clips.values():
        c.setdefault("seconds", secs.get(c["file"]))
    manifest = {"lab": lid, "engine": "kokoro", "speed": a.speed, "voice": a.voice, "clips": clips}
    keep = " ".join(shlex.quote(c["file"]) for c in clips.values())
    sh = (f"cd {shlex.quote(out_dir)} && cat > narration.json && "
          f"for f in *.mp3; do case \" {keep} \" in *\" $f \"*) ;; *) rm -f \"$f\";; esac; done")
    if native:
        Path(out_dir).mkdir(parents=True, exist_ok=True)
        Path(out_dir, "narration.json").write_text(json.dumps(manifest, indent=1))
        for f in Path(out_dir).glob("*.mp3"):
            if f.name not in keep.split():
                f.unlink()
    else:
        subprocess.run([*VM, "sh", "-c", sh], input=json.dumps(manifest, indent=1), text=True, check=True)
    total = sum(c.get("seconds") or 0 for c in clips.values())
    print(f"{lid} ({a.voice}): {len(clips)} clips, {total / 60:.1f} min")
    print(f"{len(jobs)} clips rendered → {out_dir}")


if __name__ == "__main__":
    main()
