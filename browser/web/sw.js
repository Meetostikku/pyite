// Offline copy of the browser labs: every file this site serves is kept in the browser's cache the first
// time it is fetched (cache first after that), and once a lab is ready the page asks for the rest of the
// Linux image (image/files.json) so every command keeps working with no network. Same origin only.
"use strict";
const CACHE = "pyite-browser-labs-v1";

self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", e => e.waitUntil((async () => {
  for (const k of await caches.keys()) if (k !== CACHE) await caches.delete(k);
  await self.clients.claim();
})()));

self.addEventListener("fetch", e => {
  const u = new URL(e.request.url);
  if (e.request.method !== "GET" || u.origin !== location.origin || u.pathname.endsWith("/__report")) return;
  // hashed image files never change: cache first. Everything else: network first, so a rebuilt page shows up,
  // and the cached copy when offline.
  const hashed = u.pathname.includes("/image/flat/");
  e.respondWith((async () => {
    const c = await caches.open(CACHE);
    if (hashed) {
      const hit = await c.match(e.request);
      if (hit) return hit;
    }
    try {
      const r = await fetch(e.request);
      if (r.ok) c.put(e.request, r.clone());
      return r;
    } catch (err) {
      const hit = await c.match(e.request, {ignoreSearch: !hashed});
      if (hit) return hit;
      throw err;
    }
  })());
});

// {precache: [urls]} from the page: fetch what is not cached yet, a few at a time; reply with progress
self.addEventListener("message", e => {
  if (!e.data || !e.data.precache) return;
  e.waitUntil((async () => {
    const c = await caches.open(CACHE), urls = e.data.precache;
    let done = 0;
    const next = async () => {
      while (urls.length) {
        const u = urls.shift();
        if (!(await c.match(u))) { try { const r = await fetch(u); if (r.ok) await c.put(u, r); } catch (_) { /* offline: later */ } }
        done++;
        if (done % 25 === 0 || !urls.length) e.source && e.source.postMessage({precached: done});
      }
    };
    await Promise.all([next(), next(), next(), next()]);
  })());
});
