// A static server for browser/dist on 127.0.0.1 (tests and local review only; it never listens on other
// addresses). Hashed image files get immutable cache headers, as the site would send. POST /__report stores
// a self-test result as tests/results/<browser>-<time>.json and prints it.
// usage: node browser/tests/serve.mjs [dir] [port] [prefix]: prefix (default /) is the path the bundle is served under,
// as on the site (/try/); anything outside it is a 404, so a page that reaches above its bundle fails here too (#2780).
// Port 0 takes a free port from the OS; the first stdout line always names the port actually bound, so callers can
// pass 0 and read it back instead of guessing a random port that another run may hold (#2863)
import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import {fileURLToPath} from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(process.argv[2] || path.join(here, "..", "dist"));
const port = +(process.argv[3] || 8790);
const prefix = (process.argv[4] || "/").replace(/\/?$/, "/");
const TYPES = {".html": "text/html; charset=utf-8", ".js": "text/javascript", ".mjs": "text/javascript", ".css": "text/css",
  ".json": "application/json", ".wasm": "application/wasm", ".svg": "image/svg+xml", ".png": "image/png",
  ".woff2": "font/woff2", ".md": "text/markdown; charset=utf-8", ".yaml": "text/yaml"};
const server = http.createServer((req, res) => {
  const url = new URL(req.url, "http://x");
  if (req.method === "POST" && url.pathname.endsWith("/__report")) {
    let body = ""; req.on("data", d => body += d);
    req.on("end", () => {
      const j = JSON.parse(body), ua = j.ua || "";
      const who = /Version\/[\d.]+ Safari/.test(ua) && !/Chrome/.test(ua) ? "safari" : /Firefox/.test(ua) ? "firefox" : "chromium";
      fs.mkdirSync(path.join(here, "results"), {recursive: true});
      const f = path.join(here, "results", `${who}-${Date.now()}.json`);
      fs.writeFileSync(f, JSON.stringify(j, null, 1));
      console.log("REPORT", who, j.ok ? "PASS" : "FAIL", f);
      res.end("ok");
    });
    return;
  }
  if (!url.pathname.startsWith(prefix)) { res.writeHead(404); return res.end("not found"); }
  let p = path.join(root, decodeURIComponent(url.pathname.slice(prefix.length - 1)));
  if (!p.startsWith(root)) { res.writeHead(403); return res.end(); }
  if (fs.existsSync(p) && fs.statSync(p).isDirectory()) p = path.join(p, "index.html");
  fs.readFile(p, (err, data) => {
    if (err) { res.writeHead(404); return res.end("not found"); }
    const immutable = /\/flat\//.test(p);
    res.writeHead(200, {"Content-Type": TYPES[path.extname(p)] || "application/octet-stream",
      "Cache-Control": immutable ? "public, max-age=31536000, immutable" : "no-cache"});
    res.end(data);
  });
}).listen(port, "127.0.0.1", () => console.log(`serving ${root} on http://127.0.0.1:${server.address().port}${prefix}`));
// the test that started this server died early (an error, a timeout, a kill): stop too. An orphaned server keeps
// the test's stderr open, so an ssh that ran the test never returns and holds the Yoga's browser lock (#3019)
const parent = process.ppid;
setInterval(() => { if (process.ppid !== parent) process.exit(0); }, 1000).unref();
