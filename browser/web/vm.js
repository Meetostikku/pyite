// The browser lab VM: v86 (an x86 emulator in WebAssembly) running the PYITE Linux image from ./image/.
// Serial 0 is a command channel framed by pyite-do (guest/usr/local/bin); serial 1 is the learner's terminal.
// Nothing here talks to another host: every file comes from this site.
"use strict";

class BrowserVM {
  constructor({base = "./", memMB = 512, onProgress = () => {}, onTerm = () => {}} = {}) {
    this.base = base; this.memMB = memMB; this.onProgress = onProgress; this.onTerm = onTerm;
    this.buf = ""; this.waiters = []; this.seq = 0; this.bytes = 0; this.marks = {};
  }

  // boot → resolves when the guest's command channel answers. onProgress({stage, loaded, total})
  boot() {
    const t0 = performance.now();
    return new Promise((resolve, reject) => {
      const emu = this.emu = new V86({
        wasm_path: this.base + "v86/v86.wasm",
        memory_size: this.memMB * 1024 * 1024,
        vga_memory_size: 2 * 1024 * 1024,
        bios: {url: this.base + "v86/seabios.bin"},
        vga_bios: {url: this.base + "v86/vgabios.bin"},
        filesystem: {baseurl: this.base + "image/flat/", basefs: this.base + "image/fs.json"},
        bzimage_initrd_from_filesystem: true,
        cmdline: "rw console=ttyS0 root=host9p rootfstype=9p tsc=reliable mitigations=off random.trust_cpu=on quiet",
        uart1: true, uart2: true,   // the learner's terminals (Linux does not find v86's fourth UART, at 0x2e8)
        autostart: true,
        disable_keyboard: true, disable_mouse: true, disable_speaker: true,
      });
      emu.add_listener("download-progress", e => {
        this.onProgress({stage: "download", file: e.file_name, loaded: e.loaded, total: e.total});
      });
      emu.add_listener("emulator-loaded", () => { this._keepFiles(); this._flushAfterReply(); });
      emu.add_listener("emulator-ready", () => { this.marks.ready_ms = Math.round(performance.now() - t0); this.onProgress({stage: "boot"}); });
      emu.add_listener("serial0-output-byte", b => {
        this.buf += String.fromCharCode(b);
        if (this.buf.length > 4e6) this.buf = this.buf.slice(-1e6);
        for (const w of [...this.waiters]) w();
      });
      const pending = {1: [], 2: []};
      for (const n of [1, 2]) emu.add_listener(`serial${n}-output-byte`, b => { pending[n].push(b); });
      setInterval(() => { for (const n of [1, 2]) if (pending[n].length) { this.onTerm(n, new Uint8Array(pending[n])); pending[n] = []; } }, 16);
      const tmo = setTimeout(() => reject(new Error("the VM did not finish booting in 120 s")), 120000);
      this._until(/PYITE_CONTROL_READY/, () => {
        clearTimeout(tmo);
        this.marks.shell_ms = Math.round(performance.now() - t0);
        this.onProgress({stage: "ready"});
        resolve(this.marks);
      });
    });
  }

  // v86's 9p drops a file's contents as soon as the guest closes it, so every `ip` or `busybox` run fetched
  // and decompressed its binaries again (hundreds of times per lab start). Keep them, up to keepMB, least
  // recently used first out.
  _keepFiles(keepMB = 96) {
    const mem = this.emu.fs9p && this.emu.fs9p.storage && this.emu.fs9p.storage.storage;
    if (!mem || !mem.filedata || mem._pyiteKeep) return;
    mem._pyiteKeep = true;
    const lru = new Map();   // sha256 name → size, in use order
    let total = 0;
    const touch = k => { const v = mem.filedata.get(k); if (!v) return; if (lru.has(k)) total -= lru.get(k); lru.delete(k); lru.set(k, v.length); total += v.length; };
    const read = mem.read.bind(mem), cache = mem.cache.bind(mem);
    mem.read = async (k, ...a) => { const r = await read(k, ...a); if (r) touch(k); return r; };
    mem.cache = async (k, d) => { await cache(k, d); touch(k);
      for (const [old, size] of lru) { if (total <= keepMB * 1e6) break; lru.delete(old); total -= size; mem.filedata.delete(old); } };
    mem.uncache = () => {};   // eviction is the LRU's job now
    // several processes opening one file at once (python3 in every host node) each fetched it: share one fetch
    const wrap = this.emu.fs9p.storage, load = wrap.load_from_server && wrap.load_from_server.bind(wrap);
    if (load) {
      const inflight = new Map();
      wrap.load_from_server = (k, ...a) => {
        if (!inflight.has(k)) inflight.set(k, load(k, ...a).finally(() => inflight.delete(k)));
        return inflight.get(k);
      };
    }
  }

  // v86 (0.5.530) answers a 9p Tflush at once, while the request it flushes may still be waiting for its file;
  // that request's reply then arrives for a tag the guest has already freed (refcount underflow in p9_req_put, then
  // a corrupt slab and an oops). It happens when a process is killed in the middle of a read (pkill, lab reset).
  // The 9p protocol wants the flushed request's reply, if any, before Rflush: hold Rflush until then.
  _flushAfterReply() {
    const dev = this.emu.v86 && this.emu.v86.cpu.devices.virtio_9p;
    if (!dev || !dev.virtqueue || dev._pyiteFlush) return;
    dev._pyiteFlush = true;
    const head = chain => {   // the request's size[4] type[1] tag[2] oldtag[2], read without moving the chain on
      const idx = chain.read_buffer_idx, off = chain.read_buffer_offset, b = new Uint8Array(9);
      chain.read_buffer_idx = 0; chain.read_buffer_offset = 0;
      chain.get_next_blob(b);
      chain.read_buffer_idx = idx; chain.read_buffer_offset = off;
      return {type: b[4], tag: b[5] | b[6] << 8, oldtag: b[7] | b[8] << 8};
    };
    const busy = new Set(), held = new Map();   // tags waiting for their reply; oldtag → held Rflush replies
    const q = dev.virtqueue, pop = q.pop_request.bind(q);
    q.pop_request = () => { const c = pop(); const h = head(c); if (h.type !== 108) busy.add(h.tag); return c; };
    const send = (chain, bytes) => { chain.set_next_blob(bytes); q.push_reply(chain); q.flush_replies(); };
    dev.SendReply = chain => {
      const h = head(chain), bytes = dev.replybuffer.slice(0, dev.replybuffersize);
      if (h.type === 108 && busy.has(h.oldtag)) {
        held.set(h.oldtag, [...(held.get(h.oldtag) || []), [chain, bytes]]);
        dev._pyiteHeld = (dev._pyiteHeld || 0) + 1;   // how often it mattered (tests read it)
        return;
      }
      send(chain, bytes);
      busy.delete(h.tag);
      for (const [c, b] of held.get(h.tag) || []) send(c, b);
      held.delete(h.tag);
    };
  }

  _until(re, fn) {
    const w = () => { if (re.test(this.buf)) { this.waiters = this.waiters.filter(x => x !== w); fn(); } };
    this.waiters.push(w); w();
  }

  // run a shell script in the VM (as root, outside every lab node) → {out, rc}
  run(script, timeoutMs = 120000) {
    const id = "P" + (++this.seq) + "x" + Math.random().toString(36).slice(2, 8);
    const b64 = btoa(unescape(encodeURIComponent(script)));
    const secs = Math.max(1, Math.floor(timeoutMs / 1000) - 1);   // the VM stops it just before the page gives up
    return new Promise((resolve, reject) => {
      const from = this.buf.length;
      const t = setTimeout(() => { this.waiters = this.waiters.filter(x => x !== w); reject(new Error("timed out: " + script.slice(0, 80))); }, timeoutMs);
      const w = () => {
        const s = this.buf.indexOf(id + "_B\n", from);
        if (s < 0) return;
        const m = new RegExp("\\n" + id + "_E (\\d+)\\n").exec(this.buf.slice(s));
        if (!m) return;
        clearTimeout(t); this.waiters = this.waiters.filter(x => x !== w);
        const body = this.buf.slice(s + id.length + 3, s + m.index).replace(/\r/g, "");
        resolve({out: body, rc: +m[1]});
      };
      this.waiters.push(w);
      if (b64.length < 2000) this.emu.serial0_send(`pyite-do ${id} ${b64} ${secs}\n`);
      else {
        for (let i = 0; i < b64.length; i += 2000) this.emu.serial0_send(`pyite-put ${id} ${b64.slice(i, i + 2000)}\n`);
        this.emu.serial0_send(`pyite-do ${id} - ${secs}\n`);
      }
    });
  }

  q(s) { return "'" + String(s).replace(/'/g, `'"'"'`) + "'"; }
  // run a command inside a lab node: how = bash | sh | vtysh
  exec(node, how, cmd, timeoutMs) {
    const argv = how === "vtysh" ? `vtysh -c ${this.q(cmd)}` : `${how} -c ${this.q(cmd)}`;
    return this.run(`nx ${this.q(node)} ${argv}`, timeoutMs);
  }

  // the learner's terminals: serial n (1 or 2) shows a shell on a lab node
  termOpen(n, node, mode) { return this.run(`. /usr/local/lib/pyite/lib.sh; term_to ${n} ${this.q(node)} ${mode === "shell" ? "shell" : "cli"}`); }
  termClose(n) { return this.run(`. /usr/local/lib/pyite/lib.sh; term_to ${n}`); }
  termSend(n, data) { this.emu.serial_send_bytes(n, typeof data === "string" ? new TextEncoder().encode(data) : data); }
  termResize(n, cols, rows) {
    return this.run(`stty -F /dev/ttyS${n} rows ${rows | 0} cols ${cols | 0}; p=$(cat /run/pyite-term.${n}.pid 2>/dev/null); [ -n "$p" ] && { kill -WINCH "$p"; pkill -WINCH -P "$p"; }; true`);
  }
}

// A check's regex is Python's (labctl's re.search with re.M): \A, \Z and (?P<name>…) have no JavaScript spelling.
function pyRegex(rx) {   // a check's Python regex (labctl matches with re.M) as a JS RegExp
  let src = String(rx), flags = "m";
  const lead = /^\(\?([aiLmsux]+)\)/.exec(src);   // Python's leading inline flags, (?s) etc., are JS flags
  if (lead) { src = src.slice(lead[0].length); for (const f of lead[1]) if ("is".includes(f) && !flags.includes(f)) flags += f; }
  return new RegExp(src.replace(/\\A/g, "(?<![\\s\\S])").replace(/\\Z/g, "(?![\\s\\S])").replace(/\(\?P</g, "(?<"), flags);
}

// A lab running in the VM: start, solution steps and the lab's checks, with labctl's own check rules.
class BrowserLab {
  constructor(vm, spec) { this.vm = vm; this.spec = spec; }

  async start() {
    const t0 = performance.now();
    const r = await this.vm.run(`sh /pyite/labs/${this.spec.id}/up.sh`, 300000);
    if (!r.out.includes("LAB_UP " + this.spec.id)) throw new Error("lab start failed:\n" + r.out.slice(-2000));
    // a later lab of a series starts where the earlier ones end: labctl applies their solutions (series_goto)
    for (const s of this.spec.before || []) {
      const x = await this._step(s);
      if (x.rc) throw new Error(`lab start failed: the earlier lab's step ${s.file} on ${s.node} exited ${x.rc}:\n${x.out.slice(-1000)}`);
    }
    return Math.round(performance.now() - t0);
  }

  async _step(s) {   // one solution file on its node, as labctl's apply_config runs it
    const cmd = s.mode === "vtysh-f" ? `vtysh -f ${s.file}` : `${s.mode} -s < ${s.file}`;
    return this.vm.run(`nx ${s.node} ${cmd}`, 120000);
  }

  async solve(task) {   // task undefined: every step, in order
    const out = [];
    for (const t of this.spec.solution) {
      if (task !== undefined && t.task !== task) continue;
      for (const s of t.steps) {
        const r = await this._step(s);
        out.push({task: t.task, node: s.node, file: s.file, rc: r.rc, out: r.out});
      }
    }
    return out;
  }

  async evalCheck(c) {
    let pre = "";   // core.eval_check: a security check re-runs its defense test first, then looks at the protected host
    if (c.defense) {
      const d = await this.vm.exec(c.defense.node, c.defense.how, c.defense.cmd, 90000).catch(e => ({out: String(e), rc: 124}));
      pre = d.rc === 124 ? `[defense test re-run failed: ${d.out.trim()}]\n\n` : `[defense test re-run: ${c.defense.name}]\n${d.out.trim()}\n\n`;
      await new Promise(r => setTimeout(r, (c.pause ?? 2) * 1000));
    }
    const r = await this.vm.exec(c.node, c.how, c.cmd, (c.timeout || 30) * 1000).catch(e => ({out: String(e), rc: 124}));
    const out = pre + r.out;
    let ok = true, detail = "";
    if ("contains" in c && !out.includes(String(c.contains))) { ok = false; detail = `expected output to contain ${JSON.stringify(c.contains)}`; }
    if (ok && "not_contains" in c && out.includes(String(c.not_contains))) { ok = false; detail = `expected output NOT to contain ${JSON.stringify(c.not_contains)}`; }
    if (ok && "regex" in c && !pyRegex(c.regex).test(out)) { ok = false; detail = `expected output to match /${c.regex}/`; }
    if (ok && "jq" in c) {
      const j = await this.vm.run(`printf %s ${this.vm.q(r.out)} | jq -M -r ${this.vm.q(c.jq)}`);   // the command's own output, not the defense test's
      if (j.out.trim() !== String(c.equals ?? "true")) { ok = false; detail = `jq ${c.jq} = ${JSON.stringify(j.out.trim())}`; }
    }
    return {name: c.name || c.cmd, node: c.node, cmd: c.cmd, ok, detail, hint: c.hint || "", output: out.slice(-4000), baseline: !!c.baseline || /^baseline:/i.test(c.name || "")};   // scripts/test-labs.py is_baseline
  }

  // run_checks(): retry failing checks until they pass or their wait (or `wait` s for all) runs out
  async checks(wait = 0) {
    const cs = this.spec.checks, start = performance.now();
    const limits = cs.map(c => Math.max(wait, +c.wait || 0) * 1000);
    const res = [];
    for (const c of cs) res.push(await this.evalCheck(c));
    while (res.some((r, i) => !r.ok && performance.now() - start < limits[i])) {
      await new Promise(r => setTimeout(r, 3000));
      for (let i = 0; i < cs.length; i++) if (!res[i].ok) res[i] = await this.evalCheck(cs[i]);
    }
    return res;
  }
}
window.BrowserVM = BrowserVM; window.BrowserLab = BrowserLab;
