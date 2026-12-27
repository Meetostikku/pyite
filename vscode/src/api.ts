// HTTP client for the PYITE UI server (labctl/pyite/ui_server.py). Requests come from Node, not from a
// browser, so they carry no Origin or Sec-Fetch-* headers and pass the server's same-origin guard the
// way curl does; the Host header is the loopback name the server allows (localhost on any port).
import * as http from "http";

export interface RawResponse { status: number; contentType: string; body: Buffer; }

export class PyiteApi {
  constructor(public readonly base: string) {}   // e.g. http://127.0.0.1:8080

  raw(method: string, path: string, body?: string, timeoutMs = 60000): Promise<RawResponse> {
    const u = new URL(path.replace(/^\/?/, "/"), this.base);
    return new Promise((resolve, reject) => {
      const req = http.request(u, {
        method,
        headers: body !== undefined ? {"Content-Type": "application/json", "Content-Length": Buffer.byteLength(body)} : {},
        timeout: timeoutMs,
      }, res => {
        const chunks: Buffer[] = [];
        res.on("data", c => chunks.push(c));
        res.on("end", () => resolve({status: res.statusCode || 0, contentType: String(res.headers["content-type"] || ""), body: Buffer.concat(chunks)}));
        res.on("error", reject);
      });
      req.on("timeout", () => req.destroy(new Error(`${method} ${u.pathname}: no answer in ${Math.round(timeoutMs / 1000)} s`)));
      req.on("error", reject);
      if (body !== undefined) req.write(body);
      req.end();
    });
  }

  /** A request whose body arrives in pieces (a live capture never ends): the head, then each chunk, then the
   *  end or an error. Only the wait for the head times out. Returns a function that cancels it. */
  stream(method: string, path: string, body: string | undefined, on: {
    head(status: number, contentType: string): void; data(chunk: Buffer): void; end(): void; error(e: Error): void;
  }, headTimeoutMs = 120000): () => void {
    const u = new URL(path.replace(/^\/?/, "/"), this.base);
    let done = false;
    const fin = (f: () => void) => { if (!done) { done = true; f(); } };
    const req = http.request(u, {
      method,
      headers: body !== undefined ? {"Content-Type": "application/json", "Content-Length": Buffer.byteLength(body)} : {},
    }, res => {
      clearTimeout(t);
      on.head(res.statusCode || 0, String(res.headers["content-type"] || ""));
      res.on("data", c => { if (!done) on.data(c); });
      res.on("end", () => fin(() => on.end()));
      res.on("error", e => fin(() => on.error(e)));
      res.on("aborted", () => fin(() => on.error(new Error("the server closed the response"))));
    });
    const t = setTimeout(() => req.destroy(new Error(`${method} ${u.pathname}: no answer in ${Math.round(headTimeoutMs / 1000)} s`)), headTimeoutMs);
    req.on("error", e => { clearTimeout(t); fin(() => on.error(e)); });
    if (body !== undefined) req.write(body);
    req.end();
    return () => { clearTimeout(t); done = true; req.destroy(); };
  }

  async json<T = any>(method: string, path: string, body?: unknown, timeoutMs?: number): Promise<T> {
    const r = await this.raw(method, "/api" + path, body === undefined ? (method === "POST" ? "{}" : undefined) : JSON.stringify(body), timeoutMs);
    let data: any = null;
    try { data = JSON.parse(r.body.toString("utf8")); } catch { /* not JSON */ }
    if (r.status >= 400) throw new Error((data && data.error) || `${method} ${path}: HTTP ${r.status}`);
    return data as T;
  }

  get<T = any>(path: string, timeoutMs?: number) { return this.json<T>("GET", path, undefined, timeoutMs); }
  post<T = any>(path: string, body: unknown = {}, timeoutMs?: number) { return this.json<T>("POST", path, body, timeoutMs); }

  /** True when a PYITE UI answers at this base URL. */
  async alive(timeoutMs = 3000): Promise<boolean> {
    try { await this.json("GET", "/install", undefined, timeoutMs); return true; } catch { return false; }
  }
}

export interface LabSummary {
  id: string; title: string; module: string; module_title: string; area: string; type: string; order: number;
  level: string; duration: number; summary: string; has_solution: boolean; troubleshooting: boolean;
  track: string; series: any; tasks: number; running: boolean; size?: string; variant_of?: string | null; uid?: string | null; module_pos?: number | null; lab_sequence?: boolean;
}

export interface Job { action?: string; state?: "running" | "done" | "error"; log?: string; }
