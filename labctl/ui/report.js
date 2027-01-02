// "⚑ Report a problem" (Gitea #2845): a small dialog that turns what the learner saw into a prefilled GitHub
// issue. PYITE itself sends nothing — no fetch, no beacon. The learner's own click on "Open on GitHub" opens
// github.com in a new tab with the title and body in the URL, and "Copy report" puts the same text on the
// clipboard (offline, or a URL too long for GitHub). Installed PYITE and the browser labs both load this file
// (browser/build.py copies labctl/ui as it is). The builders at the top are pure, and node runs them in
// labctl/tests/test_report.py; the dialog below them only runs in a page.
(function (root) {
  "use strict";

  const NEW_ISSUE = "https://github.com/Meetostikku/pyite/issues/new";
  // GitHub refuses an issues/new link much past 8 KB; stay under it, with room for the browser's own limits
  const MAX_URL = 8000;
  // the three choices; label: one the GitHub repo has (gh label list), or none
  const KINDS = [
    {id: "text", text: "Something in the text is wrong", short: "Wrong in the text", label: "documentation"},
    {id: "lab", text: "The lab didn't work", short: "Lab didn't work", label: "bug"},
    {id: "other", text: "Other", short: "Problem", label: ""},
  ];
  const kindOf = id => KINDS.find(k => k.id === id) || KINDS[2];

  // "Firefox 133", "Edge 131", "Chrome 131", "Safari 18.2": the family and its version, nothing else of the UA
  function browserName(ua) {
    ua = String(ua || "");
    const m = (re, name) => { const x = ua.match(re); return x ? `${name} ${x[1]}` : ""; };
    return m(/Edg(?:e|A|iOS)?\/(\d+)/, "Edge") || m(/OPR\/(\d+)/, "Opera") || m(/Firefox\/(\d+)/, "Firefox")
      || m(/FxiOS\/(\d+)/, "Firefox") || m(/CriOS\/(\d+)/, "Chrome") || m(/Chrom(?:e|ium)\/(\d+)/, "Chrome")
      || (/Safari\//.test(ua) && m(/Version\/(\d+(?:\.\d+)?)/, "Safari")) || "unknown";
  }

  // f: {kind, text, lab, part, section, browser, version}. Every field that goes with the report, and only those.
  // part: the title of the workbook section being read; section: true when it isn't a Part (#3000), so it goes as
  // "Section: Introduction", not "Part: Introduction"
  const partKey = f => f.section ? "Section" : "Part";
  function fields(f) {
    return [["Lab", f.lab ? "`" + f.lab + "`" : "none open"], [partKey(f), f.part || "not known"],
      ["Browser", f.browser || "unknown"], ["PYITE", f.version || "unknown"]];
  }

  function title(f) {
    const k = kindOf(f.kind), first = String(f.text || "").trim().split(/\r?\n/)[0].replace(/\s+/g, " ");
    const what = first.length > 60 ? first.slice(0, 59).trimEnd() + "…" : first;
    return `[${f.lab || "pyite"}] ${k.short}${what ? ": " + what : ""}`;
  }

  function body(f) {
    const text = String(f.text || "").trim() || "(not filled in)";
    return `**${kindOf(f.kind).text}**\n\n### What happened?\n\n${text}\n\n---\n\n`
      + fields(f).map(([k, v]) => `- **${k}:** ${v}`).join("\n")
      + "\n\n<sub>Sent with PYITE's Report a problem.</sub>\n";
  }

  // the clipboard copy: the title as a heading, then the body
  function plain(f) { return `${title(f)}\n\n${body(f)}`; }

  // {url, tooLong}: the issues/new link with title, body and the kind's label
  function issueUrl(f, max = MAX_URL) {
    const q = new URLSearchParams({title: title(f), body: body(f)});
    const label = kindOf(f.kind).label;
    if (label) q.set("labels", label);
    // URLSearchParams writes spaces as "+", which GitHub reads as spaces; %20 is the same and safer in any reader
    const url = `${NEW_ISSUE}?${q.toString().replace(/\+/g, "%20")}`;
    return {url, tooLong: url.length > max};
  }

  const REPORT = {NEW_ISSUE, MAX_URL, KINDS, browserName, fields, title, body, plain, issueUrl};

  // ------------------------------------------------------------------------------------- the dialog (pages only)

  // the workbook section the learner is reading: the last whose top is above the workbook's top edge, else the
  // first in view. Empty when no workbook is drawn or it's hidden (another tab of its group in front).
  function currentPart() {
    const wb = typeof WBFOLD !== "undefined" ? WBFOLD : root.WBFOLD, ctl = wb && wb.cur, secs = ctl && ctl.secs;
    if (!secs || !secs.length || !secs[0].sec.isConnected) return "";
    const box = secs[0].sec.closest(".panel") || secs[0].sec.parentElement;
    const top = box.getBoundingClientRect().top;
    if (!box.getClientRects().length || box.getBoundingClientRect().height === 0) return "";
    let at = secs[0];
    for (const s of secs) { if (s.sec.getBoundingClientRect().top <= top + 60) at = s; else break; }
    return at.title;
  }
  // a section that isn't a Part: the ones play.js doesn't count as Parts (Introduction, Before you start, Reference, …)
  const NOT_PART = /^(Reference|Before you start|Check your understanding|Where you'll see this|Introduction)\b/i;
  const isSection = t => !!t && (typeof PART_SKIP !== "undefined" ? PART_SKIP : NOT_PART).test(t.trim());

  async function copyText(text) {
    try { await navigator.clipboard.writeText(text); return true; } catch { /* not a secure page: the old way */ }
    const t = document.createElement("textarea");
    t.value = text; t.setAttribute("readonly", ""); t.style.cssText = "position:fixed;left:-9999px;top:0";
    document.body.appendChild(t); t.select();
    let ok = false;
    try { ok = document.execCommand("copy"); } catch { ok = false; }
    t.remove();
    return ok;
  }

  const h = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]));

  // ctx: {lab, version}. The Part and browser are read when the dialog opens.
  function openReport(ctx) {
    if (document.querySelector(".qover .report")) return;
    const part = currentPart();
    const base = {lab: ctx.lab || "", part, section: isSection(part), browser: browserName(navigator.userAgent),
      version: ctx.version || "unknown"};
    const ov = document.createElement("div"); ov.className = "qover";
    ov.innerHTML = `<div class="quiz report" role="dialog" aria-modal="true" aria-labelledby="rpTitle">
      <div class="qhead"><b id="rpTitle">⚑ Report a problem</b><button class="icon qx" aria-label="Close" data-tip>✕</button></div>
      <fieldset class="rpkinds"><legend class="sr">What kind of problem?</legend>${KINDS.map((k, i) =>
        `<label><input type="radio" name="rpkind" value="${k.id}"${i === 0 ? " checked" : ""}><span>${h(k.text)}</span></label>`).join("")}</fieldset>
      <label class="rpwhat" for="rpText">What happened?</label>
      <textarea id="rpText" rows="5" placeholder="What you did, what you expected, and what you saw instead. For a wrong fact, quote the sentence."></textarea>
      <p class="rpsent muted">Sent with it: lab <code>${h(base.lab || "none")}</code> · ${partKey(base)}: ${h(base.part || "not known")}
        · browser: ${h(base.browser)} · PYITE ${h(base.version)}. Nothing else. PYITE sends nothing itself:
        <i>Open on GitHub</i> opens a new issue in your browser, for you to check and submit.</p>
      <p class="rpnote" role="status" aria-live="polite"></p>
      <div class="qfoot"><span class="spacer"></span><button class="primary rpopen">Open on GitHub</button><button class="rpcopy">Copy report</button><button class="rpcancel">Cancel</button></div>
    </div>`;
    document.body.appendChild(ov);
    const box = ov.querySelector(".report"), ta = box.querySelector("#rpText"), note = box.querySelector(".rpnote");
    const open = box.querySelector(".rpopen"), copy = box.querySelector(".rpcopy");
    const now = () => ({...base, kind: box.querySelector("input[name=rpkind]:checked").value, text: ta.value});
    const close = () => { ov.remove(); document.removeEventListener("keydown", key); };
    const key = e => { if (e.key === "Escape") close(); };
    const update = () => {
      const empty = !ta.value.trim(), {tooLong} = issueUrl(now());
      open.disabled = empty || tooLong; copy.disabled = empty;
      note.textContent = tooLong ? "This report is too long for a GitHub link. Use Copy report, then paste it into a new issue on GitHub."
        : navigator.onLine === false ? "You seem to be offline. Use Copy report, and paste it into a GitHub issue when you're back online." : "";
      note.classList.toggle("warn", !!note.textContent);
    };
    document.addEventListener("keydown", key);
    ov.addEventListener("click", e => { if (e.target === ov) close(); });
    box.querySelector(".qx").onclick = close;
    box.querySelector(".rpcancel").onclick = close;
    ta.oninput = update;
    box.querySelectorAll("input[name=rpkind]").forEach(r => r.onchange = update);
    open.onclick = () => {
      const {url, tooLong} = issueUrl(now());
      if (tooLong) return update();
      window.open(url, "_blank", "noopener,noreferrer");
      close();
    };
    copy.onclick = async () => {
      const ok = await copyText(plain(now()));
      if (ok) note.textContent = `Copied. Paste it into a new issue at ${NEW_ISSUE.replace("https://", "")}.`;
      else {   // no clipboard (a plain-http page, a refusal): the whole report, selected, to copy by hand
        note.innerHTML = `Couldn't reach the clipboard. Copy this yourself:<textarea class="rpfull" readonly rows="8"></textarea>`;
        const full = note.querySelector(".rpfull"); full.value = plain(now()); full.select();
      }
      note.classList.toggle("warn", !ok);
    };
    update();
    ta.focus();
    return box;
  }
  REPORT.open = openReport;
  REPORT.currentPart = currentPart;

  if (typeof module === "object" && module.exports) module.exports = REPORT;
  else root.PYITE_REPORT = REPORT;
})(typeof window !== "undefined" ? window : globalThis);
