// The Help window (help.html): the learner's user guide from docs/, opened by "?" and Panels ▾ (app.js
// openHelp). Markdown drawn with marked, like the workbook; a contents column built from the headings (folded
// behind a Contents button when the window is narrow); GitHub's heading ids, so #anchors written for the
// guide on GitHub work here; links to other docs/*.md open in this window with a way back; images come
// from docs/img and docs/images (ui_server serves those and the guides, nothing else).
"use strict";
const HELP_DOC = "USER_GUIDE.md";      // the guide the Help window shows
const HELP_FALLBACK = "UI_GUIDE.md";   // shown while HELP_DOC does not exist yet
const esc = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]));
const $ = (s, root = document) => root.querySelector(s);
const $$ = (s, root = document) => [...root.querySelectorAll(s)];

const helpSlug = (text, used) => {
  const base = text.trim().toLowerCase().replace(/[^\p{L}\p{N}\s_-]/gu, "").replace(/\s/g, "-");
  let s = base, n = 0;
  while (used.has(s)) s = `${base}-${++n}`;
  used.add(s);
  return s;
};
async function fetchDoc(name) {
  const r = await fetch(`/docs/${encodeURIComponent(name)}`);
  if (!r.ok) throw new Error(`${name}: ${r.status === 404 ? "not found" : r.statusText}`);
  return r.text();
}
// renderHelp(el, name, frag, back): the guide (or another docs/*.md it links to) with its contents
async function renderHelp(el, name = HELP_DOC, frag = "", back = null) {
  let md;
  try {
    if (name === HELP_DOC) {
      const list = await (await fetch("/api/docs")).json();
      if (!list.includes(HELP_DOC)) name = HELP_FALLBACK;
    }
    md = await fetchDoc(name);
  } catch (e) { el.innerHTML = `<div class="panel md"><p class="bad">The guide could not be loaded: ${esc(e.message)}</p></div>`; return; }
  const body = document.createElement("div");
  body.className = "hbody md";
  body.innerHTML = marked.parse(md);
  // headings get ids (prefixed, so they can't clash with the page's own) and become the contents
  const used = new Set(), toc = [];
  $$("h1, h2, h3", body).forEach(h => {
    const s = helpSlug(h.textContent, used);
    h.id = "help-" + s; h.dataset.slug = s;
    if (h.tagName !== "H1") toc.push(`<li class="l${h.tagName[1]}"><a href="#${esc(s)}" data-slug="${esc(s)}">${esc(h.textContent)}</a></li>`);
  });
  // images sit next to the guide in docs/ (img/x.png, images/x.png, docs/images/x.png)
  $$("img", body).forEach(img => {
    const src = img.getAttribute("src") || "";
    if (/^(https?:|data:|\/)/i.test(src)) return;
    img.src = "/docs/" + src.replace(/^\.\//, "").replace(/^docs\//, "");
    img.loading = "lazy";
  });
  // links: #anchors scroll here, other guides open here, the web in a new tab; the rest is plain text
  $$("a[href]", body).forEach(a => {
    const href = a.getAttribute("href");
    if (href.startsWith("#")) { a.dataset.slug = href.slice(1); return; }
    const m = /^(?:\.\/)?(?:docs\/)?([A-Za-z0-9][A-Za-z0-9_.-]*\.md)(?:#(.*))?$/.exec(href);
    if (m) { a.dataset.doc = m[1]; a.dataset.frag = m[2] || ""; return; }
    if (/^https?:/i.test(href)) { a.target = "_blank"; a.rel = "noopener"; return; }
    const span = document.createElement("span"); span.className = "hrepo";
    span.innerHTML = a.innerHTML; span.dataset.tip = `In the PYITE repository: ${href.replace(/^(\.\.\/)+/, "")}`;
    a.replaceWith(span);
  });
  const title = ($("h1", body) || {}).textContent || name;
  document.title = `${title} · PYITE`;
  el.innerHTML = `<div class="panel help"><div class="hgrid"><nav class="htoc" aria-label="Contents of the guide">
      ${back ? `<button class="hback">← ${esc(back.title)}</button>` : ""}
      <div class="htitle">${esc(title)}</div><button class="htoggle" aria-expanded="false">Contents ▾</button><ul>${toc.join("")}</ul></nav></div></div>`;
  $(".hgrid", el).appendChild(body);
  if (back) $(".hback", el).onclick = () => renderHelp(el, back.name, back.frag, null);
  const nav = $(".htoc", el), tog = $(".htoggle", el);   // a narrow window folds the contents behind this button
  const fold = open => { nav.classList.toggle("open", open); tog.setAttribute("aria-expanded", String(open)); tog.textContent = open ? "Contents ▴" : "Contents ▾"; };
  tog.onclick = () => fold(!nav.classList.contains("open"));
  const go = slug => {
    const h = $(`[data-slug="${CSS.escape(slug)}"]:is(h1, h2, h3)`, body);
    if (h) h.scrollIntoView({block: "start"});
    fold(false);
    $$(".htoc a", el).forEach(a => a.classList.toggle("on", a.dataset.slug === slug));
  };
  $(".panel.help", el).onclick = e => {
    const a = e.target.closest("a[data-slug], a[data-doc]"); if (!a) return;
    e.preventDefault();
    if (a.dataset.slug) return go(a.dataset.slug);
    renderHelp(el, a.dataset.doc, a.dataset.frag, a.dataset.doc === name ? back : {name, title, frag: ""});
  };
  if (frag) go(frag);
}
renderHelp(document.getElementById("helpMain"));
