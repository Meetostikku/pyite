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
    if (v === 0) return {bits: 0, zeroLabel: `0 ${unit}`};       // present in the layout, empty in this packet
    if (v === "var" || v === "variable") return {bits: null, varLabel: "variable"};
    if (typeof v === "string" && /^\d+\s*[-–]\s*\d+$/.test(v)) return {bits: null, varLabel: `${v.replace(/\s*[-–]\s*/, "–")} ${unit}`};
    throw new Error(`${where}: ${unit} must be a whole number (0 for an empty field), "var" or a range like "46-1500" (got ${JSON.stringify(v)})`);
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

  // the key under a figure: [tag, text] pairs, each wrapped to the figure's width; returns the new y
  const keyLines = (callouts, width, PAD, y, lines) => {
    for (const [t, text] of callouts) {
      const KEY = Math.max(40, Math.ceil(textW(t, FONT) * 1.05) + 12);   // a letter, or a whole name that didn't fit its size line
      const maxc = Math.max(20, Math.floor((width - PAD * 2 - KEY) / (SMALL * 0.6))), words = text.split(" ");
      let line = "", first = true;
      const flush = () => { y += 15; lines.push(`${first ? `<text class="fig-t fig-strong" x="${PAD}" y="${y}">${esc(t)}</text>` : ""}<text class="fig-m" x="${PAD + KEY}" y="${y}">${esc(line)}</text>`); first = false; line = ""; };
      for (const w of words) { if (line && (line + " " + w).length > maxc) flush(); line = line ? line + " " + w : w; }
      flush();
    }
    return y;
  };

  // hex: "45 00 00 54 ..." on a header figure: the packet's bytes as offset, hex and text rows (16 to a
  // row, as Wireshark and tcpdump -X show them). Each byte knows the field(s) it belongs to (up to the
  // first variable field), and the bytes of a highlighted field are highlighted here too.
  const hexBytes = hex => {
    const t = String(hex).replace(/0x/gi, "").replace(/[\s:,.-]+/g, "");
    if (!t || !/^[0-9a-fA-F]+$/.test(t) || t.length % 2) throw new Error(`hex: give whole bytes in hex, e.g. "45 00 00 54" (got ${JSON.stringify(String(hex).slice(0, 40))})`);
    return t.match(/../g).map(b => b.toLowerCase());
  };
  const fieldBytes = fields => {      // [byte index -> [field index, ...] up to the first variable field, met one?, fixed bytes]
    const owners = [];
    let bit = 0, open = false;
    for (let i = 0; i < fields.length; i++) {
      const s = size(fields[i], `field ${i + 1}`);
      if (s.bits === null) { open = true; break; }
      for (let b = Math.floor(bit / 8); b < Math.ceil((bit + s.bits) / 8); b++) (owners[b] = owners[b] || []).push(i);
      bit += s.bits;
    }
    return [owners, open, bit / 8];
  };
  function hexDump(spec, fields, PAD, top) {
    const bytes = hexBytes(spec.hex), [owners, open, fixedBytes] = fieldBytes(fields);
    if (!open && bytes.length !== fixedBytes) throw new Error(`hex: ${bytes.length} bytes, but the fields add up to ${fixedBytes}`);
    if (open && bytes.length < fixedBytes) throw new Error(`hex: ${bytes.length} bytes, fewer than the ${fixedBytes} before the first variable field`);
    const OFF = 40, CW = 20, MID = 6, GAP = 14, AW = 7.2, RH = 17, n = 16;
    const hx = i => PAD + OFF + (i % n) * CW + (i % n >= 8 ? MID : 0), ax = i => PAD + OFF + n * CW + MID + GAP + (i % n) * AW;
    const out = [`<text class="fig-m" x="${PAD}" y="${top}">The bytes on the wire: offset, hex, and as text</text>`];
    const rows = Math.ceil(bytes.length / n), y0 = top + 6;
    for (let r = 0; r < rows; r++) out.push(`<text class="fig-r fig-mono" x="${PAD}" y="${y0 + r * RH + 12}">${(r * n).toString(16).padStart(4, "0")}</text>`);
    bytes.forEach((b, i) => {
      const own = owners[i] || [], hl = own.some(k => fields[k].highlight), y = y0 + Math.floor(i / n) * RH;
      const c = parseInt(b, 16), ch = c >= 0x20 && c < 0x7f ? String.fromCharCode(c) : ".";
      const names = own.map(k => fields[k].name).join(", ") || (open ? "after the fixed fields" : "");
      out.push(`<g class="fig-byte">${tip(`byte ${i}: 0x${b}`, names)}` +
        `<rect class="${hl ? "fig-f fig-hl" : "fig-cell"}" x="${hx(i) + 1}" y="${y + 1}" width="${CW - 2}" height="${RH - 2}" rx="2"/>` +
        (hl ? `<rect class="fig-f fig-hl" x="${ax(i)}" y="${y + 1}" width="${AW}" height="${RH - 2}"/>` : "") +
        `<text class="fig-t fig-mono${hl ? " fig-strong" : ""}" x="${hx(i) + CW / 2}" y="${y + 12}" text-anchor="middle">${b}</text>` +
        `<text class="fig-m fig-mono" x="${ax(i) + AW / 2}" y="${y + 12}" text-anchor="middle">${esc(ch)}</text></g>`);
    });
    return [out.join(""), 6 + rows * RH, ax(n - 1) + AW + PAD];
  }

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
      if (s.bits === 0) {                      // an empty field (a keepalive's data): a dashed row of its own
        if (bit) throw new Error(`${where}: a 0-byte field starts a row: the fields before it end part-way through one`);
        const x = X(0), y = Y(row), w = W * B, line = `${f.value != null ? f.value : "empty"} · ${s.zeroLabel}`;
        out.push(`<g>${tip(f.name, `${s.zeroLabel}: in the layout, empty in this packet`, f.value != null && `value: ${f.value}`, f.about)}` +
          `<rect class="${cls} fig-gone" x="${x}" y="${y}" width="${w}" height="${RH}"/>` +
          `<text class="fig-t${f.highlight ? " fig-strong" : ""}" x="${x + w / 2}" y="${y + RH / 2 - 3}" text-anchor="middle">${esc(f.name)}</text>` +
          `<text class="fig-m" x="${x + w / 2}" y="${y + RH / 2 + 12}" text-anchor="middle">${esc(line)}</text></g>`);
        row++;
        return;
      }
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
    y = keyLines(callouts, width, PAD, y, lines);
    let dumpW = 0;
    if (spec.hex != null) { const [svg, h, w] = hexDump(spec, fields, PAD, y + 18); lines.push(svg); y += h + 18; dumpW = w; }
    const height = y + 8;
    return wrap(Math.max(width, dumpW, noteW(spec, PAD)), height, spec.title, headSvg + ruler.join("") + out.join("") + lines.join(""));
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

  // ------------------------------------------------------------------ type: labels (an MPLS label stack, RFC 3032 §2.1)
  // entries: top first; each a label number or {label, tc, ttl, s, name, about, highlight}. S is worked
  // out (1 on the bottom entry only); an s: that disagrees is an error. With hops:, one stack per hop.
  const LABEL_KEYS = ["label", "tc", "ttl", "s", "name", "about", "highlight"];
  const labelEntry = (e, i, n, where) => {
    const o = (e !== null && typeof e === "object") ? e : {label: e};
    for (const k of Object.keys(o)) if (!LABEL_KEYS.includes(k)) throw new Error(`${where}: unknown key '${k}' (an entry takes ${LABEL_KEYS.join(", ")})`);
    const int = (k, max) => {
      const v = o[k];
      if (v == null) return null;
      if (!Number.isInteger(v) || v < 0 || v > max) throw new Error(`${where}: ${k} is a whole number from 0 to ${max} (got ${JSON.stringify(v)})`);
      return v;
    };
    if (o.label == null) throw new Error(`${where}: needs a label`);
    const e2 = {...o, label: int("label", 1048575), tc: int("tc", 7), ttl: int("ttl", 255), s: i === n - 1 ? 1 : 0};
    if (o.s != null && o.s !== e2.s) throw new Error(`${where}: s is ${e2.s} here (1 only on the bottom entry, RFC 3032 §2.1), not ${JSON.stringify(o.s)}`);
    return e2;
  };
  const labelKey = [["S", "Bottom of Stack, 1 bit: 1 on the last entry only"], ["TC", "Traffic Class, 3 bits (called EXP before RFC 5462)"],
    ["TTL", "Time to Live, 8 bits"]];
  function labels(spec) {
    const hops = spec.hops;
    if ((spec.entries != null) === (hops != null)) throw new Error("labels: give entries: (one stack) or hops: (a stack per hop), not both");
    const PAD = 6, [headSvg, headH] = heading(spec, PAD), out = [headSvg], lines = [];
    const payload = spec.payload != null ? String(spec.payload) : "";
    if (spec.entries != null) {
      if (!Array.isArray(spec.entries) || !spec.entries.length) throw new Error("labels: entries is a list, top label first");
      const es = spec.entries.map((e, i, a) => labelEntry(e, i, a.length, `entry ${i + 1}`));
      // to scale, as a header: 32 bits a row, one row per entry, its name (or top / bottom) to the left
      const B = 16, RH = 40, RULER = 28, top = headH + RULER;
      const side = es.map((e, i) => e.name != null ? String(e.name) : i === 0 ? "top" : i === es.length - 1 ? "bottom" : "");
      const G = Math.max(...side.map(t => textW(t, FONT)), 0) + 14, X = b => PAD + G + b * B, width = X(32) + PAD;
      for (let b = 0; b < 32; b++) {
        if (b % 10 === 0) out.push(`<text class="fig-r" x="${X(b + 0.5)}" y="${top - 16}" text-anchor="middle">${b / 10}</text>`);
        out.push(`<text class="fig-r" x="${X(b + 0.5)}" y="${top - 5}" text-anchor="middle">${b % 10}</text>`);
      }
      const parts = [["Label", 20, "label"], ["TC", 3, "tc"], ["S", 1, "s"], ["TTL", 8, "ttl"]];
      es.forEach((e, r) => {
        const y = top + r * RH, cls = e.highlight ? "fig-f fig-hl" : "fig-f";
        out.push(`<text class="fig-t${e.highlight ? " fig-strong" : ""}" x="${PAD}" y="${y + RH / 2 + 4}">${esc(side[r])}</text>`);
        let b = 0;
        for (const [nm, bits, k] of parts) {
          const x = X(b), w = bits * B, v = e[k], cx = x + w / 2;
          const line = v == null ? "" : k === "label" ? `${v} · 20 bits` : String(v);
          out.push(`<g>${tip(`${nm}${side[r] ? ` of the ${side[r]} entry` : ""}`, `${bits} bit${bits > 1 ? "s" : ""}`, v != null && `value: ${v}`, e.about)}` +
            `<rect class="${cls}" x="${x}" y="${y}" width="${w}" height="${RH}"/>` +
            `<text class="fig-t${e.highlight ? " fig-strong" : ""}" x="${cx}" y="${y + RH / 2 + (line ? -3 : 4)}" text-anchor="middle">${nm}</text>` +
            (line ? `<text class="fig-m" x="${cx}" y="${y + RH / 2 + 12}" text-anchor="middle">${esc(line)}</text>` : "") + "</g>");
          b += bits;
        }
      });
      let y = top + es.length * RH;
      if (payload) {
        out.push(`<g>${tip(payload, "carried under the stack, not part of it")}<rect class="fig-f fig-gone" x="${X(0)}" y="${y}" width="${32 * B}" height="${RH}"/>` +
          `<text class="fig-t" x="${X(16)}" y="${y + RH / 2 + 4}" text-anchor="middle">${esc(payload)}</text></g>`);
        y += RH;
      }
      y += 16;
      out.push(`<text class="fig-m" x="${width - PAD}" y="${y}" text-anchor="end">${es.length} entr${es.length === 1 ? "y" : "ies"} · ${es.length * 4} bytes</text>`);
      y = keyLines(labelKey, width, PAD, y, lines);
      return wrap(Math.max(width, noteW(spec, PAD)), y + 8, spec.title, out.join("") + lines.join(""));
    }
    // hops: one row per hop; entries line up from the bottom, so a pushed label appears on the left and a
    // popped one leaves an empty dashed slot; a label that changed since the previous hop is highlighted
    if (!Array.isArray(hops) || !hops.length) throw new Error("labels: hops is a list");
    const stacks = hops.map((h, hi) => {
      if (!h || typeof h !== "object" || !h.at) throw new Error(`hop ${hi + 1}: needs at: (where on the path, e.g. "r1 → r2")`);
      for (const k of Object.keys(h)) if (!["at", "labels", "payload"].includes(k)) throw new Error(`hop ${hi + 1}: unknown key '${k}' (a hop takes at, labels, payload)`);
      const ls = h.labels == null ? [] : h.labels;
      if (!Array.isArray(ls)) throw new Error(`hop ${hi + 1}: labels is a list, top label first ([] for none)`);
      return ls.map((e, i) => labelEntry(e, i, ls.length, `hop ${hi + 1} entry ${i + 1}`));
    });
    const depth = Math.max(1, ...stacks.map(s => s.length));
    // TC and TTL get a column only when some entry gives them (the label and S always do)
    const LW = Math.max(52, ...stacks.flat().map(e => textW(e.label, FONT) + 14)), given = k => stacks.flat().some(e => e[k] != null);
    const CELLS = [["Label", LW, "label"], ["TC", 28, "tc"], ["S", 22, "s"], ["TTL", 34, "ttl"]].filter(c => !["tc", "ttl"].includes(c[2]) || given(c[2]));
    const EW = CELLS.reduce((a, c) => a + c[1], 0), GAP = 6, BH = 30;
    const hopW = Math.max(...hops.map(h => textW(h.at, FONT))) + 14;
    const PW = payload || hops.some(h => h.payload) ? Math.max(56, textW(payload, FONT) + 14, ...hops.map(h => textW(h.payload ?? "", SMALL + 0.5) + 14)) : 0;
    const colX = c => PAD + hopW + c * (EW + GAP), payX = colX(depth), sizeX = payX + (PW ? PW + GAP : 0);
    const width = sizeX + 78 + PAD;
    let y = PAD + headH;
    out.push(`<text class="fig-m" x="${width - PAD}" y="${y + 2}" text-anchor="end">first on the wire →</text>`);
    y += 10;
    for (let c = 0; c < depth; c++) {
      let x = colX(c);
      for (const [nm, w] of CELLS) { out.push(`<text class="fig-m" x="${x + w / 2}" y="${y + 10}" text-anchor="middle">${nm}</text>`); x += w; }
    }
    if (PW) out.push(`<text class="fig-t fig-strong" x="${payX + PW / 2}" y="${y + 10}" text-anchor="middle">${esc(payload)}</text>`);
    y += 18;
    let prev = [];
    hops.forEach((h, hi) => {
      const st = stacks[hi], off = depth - st.length;
      out.push(`<text class="fig-t" x="${PAD}" y="${y + BH / 2 + 4}">${esc(h.at)}</text>`);
      for (let c = 0; c < off; c++) out.push(`<g>${tip(`no label here at ${h.at}`)}<rect class="fig-f fig-gone" x="${colX(c)}" y="${y}" width="${EW}" height="${BH}" rx="3"/></g>`);
      st.forEach((e, i) => {
        const c = off + i, before = prev[c];
        const changed = hi > 0 && (!before || before.label !== e.label);
        let x = colX(c);
        out.push(`<g>${tip(`${h.at}: label ${e.label}`, e.tc != null && `TC ${e.tc}`, `S ${e.s}`, e.ttl != null && `TTL ${e.ttl}`,
          changed && (before ? `swapped from ${before.label}` : "pushed here"), e.about)}`);
        for (const [nm, w, k] of CELLS) {
          const hl = (k === "label" && changed) || e.highlight, v = e[k];
          out.push(`<rect class="fig-f${hl ? " fig-hl" : ""}" x="${x}" y="${y}" width="${w}" height="${BH}"/>` +
            (v != null ? `<text class="fig-t${hl ? " fig-strong" : ""}" x="${x + w / 2}" y="${y + BH / 2 + 4}" text-anchor="middle">${esc(v)}</text>` : ""));
          x += w;
        }
        out.push("</g>");
      });
      prev = [];
      st.forEach((e, i) => { prev[off + i] = e; });
      if (PW) out.push(`<g>${tip(payload || "payload", h.payload)}<rect class="fig-f" x="${payX}" y="${y}" width="${PW}" height="${BH}" rx="3"/>` +
        (h.payload ? `<text class="fig-t" x="${payX + PW / 2}" y="${y + BH / 2 + 4}" text-anchor="middle">${esc(h.payload)}</text>` : "") + "</g>");
      out.push(`<text class="fig-m" x="${sizeX}" y="${y + BH / 2 + 4}">${st.length ? `+${st.length * 4} bytes` : "no labels"}</text>`);
      y += BH + GAP;
    });
    y += 6;
    y = keyLines([...labelKey.filter(([t]) => CELLS.some(c => c[0] === t)),
      ["Label", `20 bits; each entry is 4 bytes${CELLS.length < 4 ? ` (${["TC", "TTL"].filter(t => !CELLS.some(c => c[0] === t)).join(" and ")} not shown)` : ""}. Highlighted: changed since the hop before. Dashed: no label there.`]],
      width, PAD, y, lines);
    return wrap(Math.max(width, noteW(spec, PAD)), y + 8, spec.title, out.join("") + lines.join(""));
  }

  // ------------------------------------------------------------------ type: address (prefix brackets)
  // address: an IPv4 or IPv6 address, drawn in full as its groups (8 × 16-bit hex groups, or 4 octets),
  // with brackets under it for parts: [{name, bits, value, about, highlight, group}] from the left.
  // Consecutive parts with the same group get a second bracket (an SRv6 locator = block + node).
  const v4 = a => {
    const m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(a);
    if (!m || m.slice(1).some(o => +o > 255)) return null;
    return m.slice(1).map(Number);
  };
  const v6 = a => {             // -> 8 numbers, or null
    if (!/^[0-9a-fA-F:.]+$/.test(a) || (a.match(/::/g) || []).length > 1) return null;
    let [l, r] = a.includes("::") ? a.split("::") : [a, null];
    const part = s => s ? s.split(":") : [];
    let L = part(l), R = r === null ? [] : part(r);
    const tail = (r === null ? L : R), last = tail[tail.length - 1];
    if (last && last.includes(".")) {                     // ::ffff:192.0.2.1
      const q = v4(last);
      if (!q) return null;
      tail.splice(tail.length - 1, 1, ((q[0] << 8) | q[1]).toString(16), ((q[2] << 8) | q[3]).toString(16));
    }
    if ([...L, ...R].some(g => !/^[0-9a-fA-F]{1,4}$/.test(g))) return null;
    const fill = 8 - L.length - R.length;
    if (r === null ? fill !== 0 : fill < 1) return null;
    return [...L, ...Array(r === null ? 0 : fill).fill("0"), ...R].map(g => parseInt(g, 16));
  };
  const parseAddress = raw => {
    const a = String(raw ?? "").trim().replace(/\/\d+$/, "");
    const q = v4(a);
    if (q) return {fam: 4, groups: q, gbits: 8, total: 32};
    const s = v6(a);
    if (s) return {fam: 6, groups: s, gbits: 16, total: 128};
    throw new Error(`address: '${raw}' is not an IPv4 or IPv6 address`);
  };
  const ADDR_PART_KEYS = ["name", "bits", "value", "about", "highlight", "group"];
  function address(spec) {
    const A = parseAddress(spec.address), parts = spec.parts;
    if (!Array.isArray(parts) || !parts.length) throw new Error("address: needs a parts: list (from the left, each with name and bits)");
    let used = 0;
    const ps = parts.map((p, i) => {
      const where = `part ${i + 1}${p && p.name ? ` (${p.name})` : ""}`;
      if (!p || typeof p !== "object" || !p.name) throw new Error(`${where}: needs a name`);
      for (const k of Object.keys(p)) if (!ADDR_PART_KEYS.includes(k)) throw new Error(`${where}: unknown key '${k}'`);
      if (!Number.isInteger(p.bits) || p.bits < 1) throw new Error(`${where}: bits is a whole number of bits (got ${JSON.stringify(p.bits)})`);
      const o = {...p, start: used, end: used + p.bits};
      used += p.bits;
      return o;
    });
    if (used > A.total) throw new Error(`address: the parts add up to ${used} bits; an IPv${A.fam} address has ${A.total}`);
    const bin = !!spec.binary;
    if (bin && A.fam !== 4) throw new Error("address: binary: true is for IPv4 addresses (an IPv6 address is 128 bits, too wide)");
    const PAD = 6, [headSvg, headH] = heading(spec, PAD), out = [headSvg];
    // geometry: a cell per hex digit (IPv6) or per bit (IPv4 binary) or per octet; groups separated by ':' or '.'
    const CELL = A.fam === 6 ? 16 : bin ? 13 : 56, PER = A.fam === 6 ? 4 : bin ? 8 : 1, SEP = A.fam === 6 ? 10 : 12;
    const GW = CELL * PER, n = A.groups.length;
    const gx = g => PAD + g * (GW + SEP);
    const xAt = (b, end) => {                    // x of bit b; at a group edge, an end sits on the left group's edge
      if (b >= A.total) return gx(n - 1) + GW;
      const g = Math.floor(b / A.gbits), off = b % A.gbits;
      if (off === 0 && end && g > 0) return gx(g - 1) + GW;
      return gx(g) + off / A.gbits * GW;
    };
    const width = gx(n - 1) + GW + PAD;
    let y = PAD + headH;
    const written = String(spec.address).trim();
    const full = A.fam === 6 ? A.groups.map(g => g.toString(16).padStart(4, "0")).join(":") : A.groups.join(".");
    if (A.fam === 6 && written.replace(/\/\d+$/, "").toLowerCase() !== full)
      out.push(`<text class="fig-m" x="${PAD}" y="${y + 6}">${esc(written)}, written out in full:</text>`), y += 14;
    // bit numbers over the start of each group
    y += 14;
    for (let g = 0; g < n; g++) out.push(`<text class="fig-r" x="${gx(g)}" y="${y}">${g * A.gbits}</text>`);
    y += 4;
    const BH = bin ? 44 : 30;
    // the group boxes, then highlighted parts over them (their stretch of each group), then the digits
    A.groups.forEach((v, g) => out.push(`<rect class="fig-f" x="${gx(g)}" y="${y}" width="${GW}" height="${BH}"/>`));
    for (const p of ps) if (p.highlight)
      for (let g = Math.floor(p.start / A.gbits); g * A.gbits < p.end; g++) {
        const x0 = Math.max(gx(g), xAt(p.start)), x1 = Math.min(gx(g) + GW, xAt(p.end, true));
        if (x1 > x0) out.push(`<rect class="fig-f fig-hl" x="${x0}" y="${y}" width="${x1 - x0}" height="${BH}"/>`);
      }
    A.groups.forEach((v, g) => {
      const x = gx(g);
      out.push(`<g>${tip(`bits ${g * A.gbits}–${(g + 1) * A.gbits - 1}`, A.fam === 6 ? v.toString(16).padStart(4, "0") : `${v} = ${v.toString(2).padStart(8, "0")}`)}` +
        `<rect class="fig-cell" x="${x}" y="${y}" width="${GW}" height="${BH}"/>`);
      if (A.fam === 6) [...v.toString(16).padStart(4, "0")].forEach((d, k) =>
        out.push(`<text class="fig-t fig-mono" x="${x + (k + 0.5) * CELL}" y="${y + BH / 2 + 4}" text-anchor="middle">${d}</text>`));
      else if (bin) {
        out.push(`<text class="fig-t fig-strong" x="${x + GW / 2}" y="${y + 16}" text-anchor="middle">${v}</text>`);
        [...v.toString(2).padStart(8, "0")].forEach((d, k) =>
          out.push(`<text class="fig-m fig-mono" x="${x + (k + 0.5) * CELL}" y="${y + 35}" text-anchor="middle">${d}</text>`));
      } else out.push(`<text class="fig-t fig-mono" x="${x + GW / 2}" y="${y + BH / 2 + 4}" text-anchor="middle">${v}</text>`);
      out.push("</g>");
      if (g < n - 1) out.push(`<text class="fig-t fig-mono" x="${x + GW + SEP / 2}" y="${y + BH / 2 + 4}" text-anchor="middle">${A.fam === 6 ? ":" : "."}</text>`);
    });
    // a part's own boundary is marked on the address: a tick through the box where a part ends mid-group
    for (const p of ps) if (p.end < A.total && p.end % A.gbits)
      out.push(`<path class="fig-cut" d="M${xAt(p.end, true)},${y - 3} L${xAt(p.end, true)},${y + BH + 3}"/>`);
    y += BH;
    // brackets: the parts, then the groups under them
    const callouts = [];
    let tag = 0;
    // a bracket under bits x0..x1: its name, then its size line (split onto lines of its own if that
    // is too wide); a name that still doesn't fit gets a letter and goes in the key. Returns lines used.
    const bracket = (x0, x1, by, l1, l2, strong, t) => {
      out.push(`<g>${t}<path class="fig-b" d="M${x0 + 1},${by} L${x0 + 1},${by + 6} L${x1 - 1},${by + 6} L${x1 - 1},${by}"/>`);
      const room = x1 - x0 - 2;
      let label = l1, subs = textW(l2, SMALL) <= room ? [l2] : l2.split(" · ");
      if (textW(l1, FONT) > room || subs.some(s => textW(s, SMALL) > room)) {
        label = String.fromCharCode(97 + tag++); subs = [];
        callouts.push([label, `${l1}, ${l2}`]);
      }
      out.push(`<text class="fig-t${strong ? " fig-strong" : ""}" x="${(x0 + x1) / 2}" y="${by + 20}" text-anchor="middle">${esc(label)}</text>`);
      subs.forEach((s, k) => out.push(`<text class="fig-m" x="${(x0 + x1) / 2}" y="${by + 33 + k * 12}" text-anchor="middle">${esc(s)}</text>`));
      out.push("</g>");
      return 1 + subs.length;
    };
    const sizeLine = (bits, end, value) => [value, `${bits} bit${bits > 1 ? "s" : ""}`, end < A.total ? `/${end}` : ""].filter(v => v != null && v !== "").join(" · ");
    y += 4;
    const levelH = n => 14 + n * 12;
    let lns = 1;
    for (const p of ps) lns = Math.max(lns, bracket(xAt(p.start), xAt(p.end, true), y, String(p.name), sizeLine(p.bits, p.end, p.value), p.highlight,
      tip(p.name, `bits ${p.start}–${p.end - 1} (${p.bits} bits)`, p.value != null && `value: ${p.value}`, p.about)));
    y += levelH(lns);
    if (ps.some(p => p.group)) {
      lns = 1;
      for (let i = 0; i < ps.length;) {
        let j = i;
        while (j + 1 < ps.length && ps[i].group && ps[j + 1].group === ps[i].group) j++;
        if (ps[i].group) lns = Math.max(lns, bracket(xAt(ps[i].start), xAt(ps[j].end, true), y, String(ps[i].group), sizeLine(ps[j].end - ps[i].start, ps[j].end), false,
          tip(ps[i].group, `bits ${ps[i].start}–${ps[j].end - 1}`)));
        i = j + 1;
      }
      y += levelH(lns);
    }
    y = keyLines(callouts, width, PAD, y - 4, out);
    return wrap(Math.max(width, noteW(spec, PAD), textW(spec.title || "", FONT) + PAD * 2), y + 8, spec.title, out.join(""));
  }

  const wrap = (w, h, title, body) =>
    `<svg class="fig" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${Math.ceil(w)} ${Math.ceil(h)}" width="${Math.ceil(w)}" role="img"` +
    `${title ? ` aria-label="${esc(title)}"` : ""}>${body}</svg>`;

  const TYPES = {header, stack, labels, address};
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
