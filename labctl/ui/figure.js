// ```figure blocks (ICD §6.6): packet headers and encapsulation stacks drawn as SVG from YAML.
// FIGURE.svg(spec) returns an SVG string or throws an Error naming the problem. Colours come from the
// UI's CSS variables (classes in style.css), so the light and dark themes need no redraw.
// Works in the browser (window.FIGURE) and in Node (module.exports) for tests.
(function (root) {
  "use strict";
  const esc = s => String(s ?? "").replace(/[&<>"]/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;"}[c]));
  const textW = (s, px) => String(s).length * px * 0.6;       // close enough for the UI's sans-serif
  const FONT = 12, SMALL = 10.5;

  // bits: 4 | bytes: 6 | bits: var | bytes: "46-1500" | bits: "0-320"  ->  {bits, varLabel}
  const size = (f, where) => {
    const has = k => f[k] !== undefined && f[k] !== null;
    if (has("bits") === has("bytes")) throw new Error(`${where}: give bits or bytes (one of them)`);
    const unit = has("bits") ? "bits" : "bytes", v = f[unit];
    if (Number.isInteger(v) && v > 0) return {bits: unit === "bits" ? v : v * 8};
    if (v === "var" || v === "variable") return {bits: null, varLabel: "variable"};
    if (typeof v === "string" && /^\d+\s*[-–]\s*\d+$/.test(v)) return {bits: null, varLabel: `${v.replace(/\s*[-–]\s*/, "–")} ${unit}`};
    throw new Error(`${where}: ${unit} must be a positive whole number, "var" or a range like "46-1500" (got ${JSON.stringify(v)})`);
  };
  const tip = (...parts) => `<title>${esc(parts.filter(Boolean).join("\n"))}</title>`;
  const zigzag = (x, y, h) => {             // ragged right edge for a variable-length field
    let d = `M${x},${y}`;
    for (let i = 1; i <= 4; i++) d += ` L${x + (i % 2 ? 5 : 0)},${y + h * i / 4}`;
    return d;
  };
  // the outline of a shortened field (RFC style, like the "/ ... /" of RFC 791's options): a zigzag
  // break in the middle of both side edges says rows are left out
  const cutBox = (x, y, w, h) => {
    const m = y + h / 2, z = (e, s) => `L${e},${m - 6 * s} L${e + 4 * s},${m - 2 * s} L${e - 4 * s},${m + 2 * s} L${e},${m + 6 * s}`;
    return `M${x},${y} L${x + w},${y} ${z(x + w, 1)} L${x + w},${y + h} L${x},${y + h} ${z(x, -1)} Z`;
  };
  // a field's size as shown: bits up to and including 32 bits (or when not whole bytes), else bytes
  const bytesText = bits => bits <= 32 || bits % 8 ? `${bits} bit${bits === 1 ? "" : "s"}` : `${bits / 8} bytes`;
  const SHOW_ROWS = 2;                      // a fixed field's whole-row part taller than this is drawn this tall
  // title and the optional note: under it, small; returns [svg, height used]
  const heading = (spec, PAD) => {
    if (!spec.title) return ["", 0];
    let svg = `<text class="fig-t fig-strong" x="${PAD}" y="15">${esc(spec.title)}</text>`;
    if (spec.note) svg += `<text class="fig-m" x="${PAD}" y="30">${esc(spec.note)}</text>`;
    return [svg, spec.note ? 37 : 22];
  };
  const noteW = (spec, PAD) => spec.title && spec.note ? textW(spec.note, SMALL) + PAD * 2 : 0;

  // ------------------------------------------------------------------ type: header (RFC bit grid)
  function header(spec) {
    const fields = spec.fields;
    if (!Array.isArray(fields) || !fields.length) throw new Error("header: needs a fields: list");
    const W = spec.width ?? 32;
    if (![8, 16, 32].includes(W)) throw new Error("header: width is 8, 16 or 32 bits per row");
    const B = Math.min(48, 512 / W), RH = 40, PAD = 6, RULER = 28;
    const [headSvg, headH] = heading(spec, PAD);
    const top = headH + RULER;
    const out = [], callouts = [];
    let bit = 0, row = 0, tag = 0, fixed = 0, varFields = 0;
    const X = b => PAD + b * B, Y = r => top + r * RH;
    fields.forEach((f, i) => {
      const where = `field ${i + 1}${f && f.name ? ` (${f.name})` : ""}`;
      if (!f || typeof f !== "object" || !f.name) throw new Error(`${where}: needs a name`);
      const s = size(f, where), cls = f.highlight ? "fig-f fig-hl" : "fig-f";
      // segments: [x0bit, x1bit, row0, rows, cut]; cut marks a whole-row part drawn shorter than it is
      const segs = [];
      if (s.bits === null) {                   // variable: to the end of this row, ragged edge; next field starts a new row
        varFields++;
        segs.push([bit, W, row, 1]);
        bit = 0; row++;
      } else {
        fixed += s.bits;
        let left = s.bits;
        if (bit) { const n = Math.min(left, W - bit); segs.push([bit, bit + n, row, 1]); left -= n; bit += n; if (bit === W) { bit = 0; row++; } }
        if (left >= W) {
          const rows = Math.floor(left / W), cut = rows > SHOW_ROWS;
          segs.push([0, W, row, cut ? SHOW_ROWS : rows, cut]);
          row += cut ? SHOW_ROWS : rows; left -= rows * W;
        }
        if (left) { segs.push([0, left, row, 1]); bit = left; }
      }
      const cut = segs.some(sg => sg[4]);
      const sizeText = s.bits ? bytesText(s.bits) : s.varLabel;
      // every field shows its size under its name ("value · size" when it has a value)
      const valueLine = `${f.value != null ? f.value + " · " : ""}${sizeText}`;
      const title = tip(f.name, s.bits ? `${s.bits} bit${s.bits > 1 ? "s" : ""}${cut ? ` (${sizeText}), drawn shorter than to scale` : ""}` : s.varLabel, f.value != null && `value: ${f.value}`, f.about);
      // the label goes in the widest segment (the tallest on a tie); a name that won't fit gets `short` or a letter tag
      const best = segs.reduce((a, b) => ((b[1] - b[0]) * 100 + b[3] > (a[1] - a[0]) * 100 + a[3] ? b : a));
      const room = (best[1] - best[0]) * B - 6;
      let label = f.name, tagged = false;
      if (textW(label, FONT) > room) {
        label = f.short && textW(f.short, FONT) <= room ? f.short : String.fromCharCode(97 + tag++);
        tagged = true;
        callouts.push([label, `${f.name}, ${sizeText}` + (f.about ? `: ${f.about}` : "") + (f.value != null ? ` (${f.value})` : "")]);
      }
      for (const [b0, b1, r0, rows, segCut] of segs) {
        const x = X(b0), y = Y(r0), w = (b1 - b0) * B, h = rows * RH;
        if (segCut) out.push(`<g>${title}<path class="${cls}" d="${cutBox(x, y, w, h)}"/></g>`);
        else if (s.bits === null) {
          out.push(`<g>${title}<path class="${cls}" d="M${x + w},${y} L${x},${y} L${x},${y + h} L${x + w},${y + h}"/>` +
            `<path class="fig-f fig-open" d="${zigzag(x + w - 5, y, h)}"/></g>`);
        } else out.push(`<g>${title}<rect class="${cls}" x="${x}" y="${y}" width="${w}" height="${h}"/></g>`);
      }
      // the other pieces of a field that runs over a row repeat its name, muted, where it fits
      for (const sg of segs) if (sg !== best && !tagged && (sg[1] - sg[0]) * B - 6 >= textW(label, SMALL))
        out.push(`<text class="fig-m" x="${X((sg[0] + sg[1]) / 2)}" y="${Y(sg[2]) + sg[3] * RH / 2 + 4}" text-anchor="middle">${esc(label)} (cont.)</text>`);
      const [b0, b1, r0, rows] = best, cx = X((b0 + b1) / 2), cy = Y(r0) + rows * RH / 2;
      // too narrow for "value · size": the value alone if it fits, and the size goes in the key under the
      // figure (a tagged field is in the key already)
      let line = valueLine;
      if (textW(line, SMALL) > room) line = f.value != null && textW(String(f.value), SMALL) <= room ? String(f.value) : "";
      const showVal = !!line;
      if (line !== valueLine && !tagged) callouts.push([label, sizeText + (f.about ? `: ${f.about}` : "") + (f.value != null ? ` (${f.value})` : "")]);
      out.push(`<text class="fig-t${f.highlight ? " fig-strong" : ""}" x="${cx}" y="${cy + (showVal ? -3 : 4)}" text-anchor="middle">${esc(label)}</text>`);
      if (showVal) out.push(`<text class="fig-m" x="${cx}" y="${cy + 12}" text-anchor="middle">${esc(line)}</text>`);
    });
    if (bit) row++;
    if (!varFields && fixed % 8) throw new Error(`header: the fields add up to ${fixed} bits, not whole bytes`);
    // ruler: bit numbers, RFC style (tens above units) for 32-bit rows
    const ruler = [];
    for (let b = 0; b < W; b++) {
      const x = X(b + 0.5);
      if (W === 32 && b % 10 === 0) ruler.push(`<text class="fig-r" x="${x}" y="${top - 16}" text-anchor="middle">${b / 10}</text>`);
      ruler.push(`<text class="fig-r" x="${x}" y="${top - 5}" text-anchor="middle">${W === 32 ? b % 10 : b}</text>`);
    }
    let y = Y(row) + 16;
    const width = PAD * 2 + W * B, lines = [];
    const total = `${fixed / 8} byte${fixed === 8 ? "" : "s"}${varFields ? " + variable" : ""}`;
    lines.push(`<text class="fig-m" x="${width - PAD}" y="${y}" text-anchor="end">${esc(total)}</text>`);
    for (const [t, text] of callouts) {
      const KEY = Math.max(40, Math.ceil(textW(t, FONT) * 1.05) + 12);   // a letter, or a whole name that didn't fit its size line
      // wrap each callout to the figure's width
      const maxc = Math.max(20, Math.floor((width - PAD * 2 - KEY) / (SMALL * 0.6))), words = text.split(" ");
      let line = "", first = true;
      const flush = () => { y += 15; lines.push(`${first ? `<text class="fig-t fig-strong" x="${PAD}" y="${y}">${esc(t)}</text>` : ""}<text class="fig-m" x="${PAD + KEY}" y="${y}">${esc(line)}</text>`); first = false; line = ""; };
      for (const w of words) { if (line && (line + " " + w).length > maxc) flush(); line = line ? line + " " + w : w; }
      flush();
    }
    const height = y + 8;
    return wrap(Math.max(width, noteW(spec, PAD)), height, spec.title, headSvg + ruler.join("") + out.join("") + lines.join(""));
  }

  // ------------------------------------------------------------------ type: stack (encapsulation, optionally per hop)
  function stack(spec) {
    const layers = spec.layers;
    if (!Array.isArray(layers) || !layers.length) throw new Error("stack: needs a layers: list (outermost first)");
    const names = layers.map((l, i) => {
      if (!l || typeof l !== "object" || !l.name) throw new Error(`layer ${i + 1}: needs a name`);
      return String(l.name);
    });
    if (new Set(names).size !== names.length) throw new Error("stack: two layers share a name");
    const sizes = layers.map((l, i) => {
      if (l.bits === undefined && l.bytes === undefined) return "";
      const s = size(l, `layer ${i + 1} (${l.name})`);
      return s.varLabel ? s.varLabel : (s.bits % 8 ? `${s.bits} bits` : `${s.bits / 8} bytes`);
    });
    const hops = spec.hops || [];
    if (!Array.isArray(hops)) throw new Error("stack: hops is a list");
    hops.forEach((h, i) => {
      if (!h || !h.at) throw new Error(`hop ${i + 1}: needs at: (where on the path, e.g. "r1 → r2")`);
      for (const k of Object.keys(h.values || {})) if (!names.includes(k)) throw new Error(`hop ${i + 1}: values names '${k}', which is not a layer`);
      for (const k of h.drop || []) if (!names.includes(k)) throw new Error(`hop ${i + 1}: drop names '${k}', which is not a layer`);
    });
    const PAD = 6, GAP = 4, BH = hops.length ? 34 : 50;
    const hopW = hops.length ? Math.max(...hops.map(h => textW(h.at, FONT))) + 14 : 0;
    const col = layers.map((l, i) => Math.max(56, textW(l.name, FONT) + 14, textW(sizes[i], SMALL) + 14,
      textW(l.note || "", SMALL) + 14, ...hops.map(h => textW((h.values || {})[l.name] ?? "", SMALL + 0.5) + 14)));
    const xs = []; let x = PAD + hopW;
    for (const w of col) { xs.push(x); x += w + GAP; }
    const width = x - GAP + PAD;
    const out = [];
    let y = PAD;
    const [headSvg, headH] = heading(spec, PAD);
    if (headSvg) { out.push(`<g transform="translate(0,${y - 3})">${headSvg}</g>`); y += headH; }
    const wire = `<text class="fig-m" x="${width - PAD}" y="${y + 2}" text-anchor="end">first on the wire →</text>`;
    out.push(wire); y += 8;
    const box = (i, y0, h, cls, lines, t) => {
      out.push(`<g>${tip(...t)}<rect class="${cls}" x="${xs[i]}" y="${y0}" width="${col[i]}" height="${h}" rx="3"/>`);
      const cx = xs[i] + col[i] / 2, n = lines.length;
      lines.forEach(([txt, c], k) => out.push(`<text class="${c}" x="${cx}" y="${y0 + h / 2 + 4 + (k - (n - 1) / 2) * 14}" text-anchor="middle">${esc(txt)}</text>`));
      out.push("</g>");
    };
    if (!hops.length) {
      layers.forEach((l, i) => box(i, y, BH, l.highlight ? "fig-f fig-hl" : "fig-f",
        [[l.name, "fig-t" + (l.highlight ? " fig-strong" : "")], ...(sizes[i] ? [[sizes[i], "fig-m"]] : []), ...(l.note ? [[l.note, "fig-m"]] : [])],
        [l.name, sizes[i], l.note, l.about]));
      y += BH;
    } else {
      // a header row names the layers once; each hop row shows that hop's values, changes highlighted
      layers.forEach((l, i) => {
        out.push(`<text class="fig-t fig-strong" x="${xs[i] + col[i] / 2}" y="${y + 12}" text-anchor="middle">${esc(l.name)}</text>`);
        if (sizes[i]) out.push(`<text class="fig-m" x="${xs[i] + col[i] / 2}" y="${y + 25}" text-anchor="middle">${esc(sizes[i])}</text>`);
      });
      y += sizes.some(Boolean) ? 32 : 20;
      const prev = {};
      hops.forEach((h, hi) => {
        out.push(`<text class="fig-t" x="${PAD}" y="${y + BH / 2 + 4}">${esc(h.at)}</text>`);
        layers.forEach((l, i) => {
          if ((h.drop || []).includes(l.name)) {
            box(i, y, BH, "fig-f fig-gone", [["not present", "fig-m"]], [l.name, `not present at ${h.at}`]);
            delete prev[l.name];
            return;
          }
          const v = (h.values || {})[l.name] ?? "";
          const changed = hi > 0 && v !== "" && prev[l.name] !== undefined && prev[l.name] !== v;
          box(i, y, BH, changed ? "fig-f fig-hl" : "fig-f", v ? [[v, changed ? "fig-t fig-strong" : "fig-t"]] : [],
            [`${l.name} at ${h.at}`, v, changed && `changed from ${prev[l.name]}`]);
          prev[l.name] = v;
        });
        y += BH + GAP;
      });
      y -= GAP;
    }
    // groups: consecutive layers with the same group get a bracket underneath ("VXLAN payload: the original frame")
    for (let i = 0; i < layers.length;) {
      const g = layers[i].group;
      let j = i;
      while (j + 1 < layers.length && g && layers[j + 1].group === g) j++;
      if (g) {
        const x0 = xs[i], x1 = xs[j] + col[j], by = y + 6;
        out.push(`<path class="fig-b" d="M${x0},${by} L${x0},${by + 6} L${x1},${by + 6} L${x1},${by}"/>`);
        out.push(`<text class="fig-m" x="${(x0 + x1) / 2}" y="${by + 20}" text-anchor="middle">${esc(g)}</text>`);
      }
      i = j + 1;
    }
    if (layers.some(l => l.group)) y += 30;
    return wrap(Math.max(width, noteW(spec, PAD)), y + PAD, spec.title, out.join(""));
  }

  const wrap = (w, h, title, body) =>
    `<svg class="fig" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${Math.ceil(w)} ${Math.ceil(h)}" width="${Math.ceil(w)}" role="img"` +
    `${title ? ` aria-label="${esc(title)}"` : ""}>${body}</svg>`;

  const TYPES = {header, stack};
  function svg(spec) {
    if (!spec || typeof spec !== "object") throw new Error("a figure is a YAML mapping with a type:");
    const f = TYPES[spec.type];
    if (!f) throw new Error(`figure type '${spec.type}' is not one of ${Object.keys(TYPES).join(", ")}`);
    return f(spec);
  }
  const api = {svg, TYPES: Object.keys(TYPES)};
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else root.FIGURE = api;
})(typeof window !== "undefined" ? window : globalThis);
