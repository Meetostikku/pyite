#!/usr/bin/env node
// Client for gui-server.mjs: one learner action in the PYITE web UI, result printed as text.
//   gui.mjs open <lab> | workbook | start | stop | reset | paste <block> [node] | type <node> <text...> | term <node> | checks
import {readFileSync} from "node:fs";
const [verb, ...a] = process.argv.slice(2);
const args = {open: {lab: a[0]}, paste: {block: +a[0], node: a[1]}, type: {node: a[0], text: a.slice(1).join(" ")}, term: {node: a[0]}}[verb] || {};
// port: GUI_PORT, else a .gui-port file in the current folder (one per parallel tester worker), else 8765
const port = process.env.GUI_PORT || (() => { try { return readFileSync(".gui-port", "utf8").trim(); } catch { return ""; } })() || 8765;
try {
  const r = await fetch(`http://127.0.0.1:${port}/${verb || "help"}`, {method: "POST", body: JSON.stringify(args)});
  console.log(await r.text());
} catch { console.log(`gui-server is not running on port ${port}`); process.exit(1); }
