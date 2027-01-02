// A lab's web pages (labctl/pyite/webproxy.py): workbook buttons and the node window's Web pages row,
// greyed while the lab is stopped (the test server runs no labs), and nothing framed.
import { test, expect, openLab, showInWorkbook } from "./fixtures.mjs";

const LAB = "auto-observability-dashboards";

test("lab detail lists the declared pages, each on its own origin", async ({ request }) => {
  const lab = await (await request.get(`/api/labs/${LAB}`)).json();
  expect(lab.web.map(w => w.label)).toEqual(["Grafana", "Prometheus", "Alertmanager"]);
  for (const w of lab.web) {
    expect(w.url).toMatch(/^http:\/\/auto-observability--monitor--\d+\.localhost:8081\/$/);
    expect(w.window).toBe(`pyite-web-auto-observability--monitor--${w.port}`);
  }
});

test("workbook web: links are buttons, greyed while the lab is stopped", async ({ page }) => {
  await openLab(page, LAB);
  const b = page.locator(".panel.md .webbtn", { hasText: "Open Grafana" }).first();
  await showInWorkbook(b);   // its section starts folded
  await expect(b).toBeVisible();
  await expect(b).toBeDisabled();
  await expect(b).toHaveAttribute("title", /press Start first/);
  await expect(page.locator(".panel.md iframe")).toHaveCount(0);
});

test("the node window lists the node's web pages", async ({ page }) => {
  await openLab(page, LAB);
  await page.evaluate(() => openNode("monitor"));
  const row = page.locator(".nodepanel .webpages");
  await expect(row.locator(".webbtn")).toHaveText(["Grafana ↗", "Prometheus ↗", "Alertmanager ↗"]);
  for (const b of await row.locator(".webbtn").all()) await expect(b).toBeDisabled();
  await page.evaluate(() => openNode("r1"));
  await expect(page.locator(".nodepanel .webpages")).toHaveCount(0);   // r1 declares none
});

// A Kubernetes Service page (#1483) and an HTTPS page (#1484), stood in for in the lab detail (the test
// server runs no labs): buttons find a Service page by its name, and the same *.localhost address opens on
// every OS when the UI is on localhost (#1485), even where page ports are handed out too.
const HUBBLE = { node: "monitor", port: 80, label: "Hubble UI", path: "/", ref: "hubble-ui", service: "kube-system/hubble-ui",
  url: "http://auto-observability--hubble-ui--80.localhost:8081/", window: "pyite-web-auto-observability--hubble-ui--80", alt_port: 8105 };
const SEARCH = { node: "monitor", port: 9200, label: "OpenSearch", path: "/", ref: "monitor", tls: true,
  url: "http://auto-observability--monitor--9200.localhost:8081/", window: "pyite-web-auto-observability--monitor--9200" };

async function upWithPages(page) {
  const d = await (await page.request.get(`/api/labs/${LAB}`)).json();
  const up = { ...d, running: true, topo_up: true, web: [...d.web, HUBBLE, SEARCH],
    readme: d.readme + "\n\n[Open Hubble UI](web:hubble-ui:80) and [Open OpenSearch](web:monitor:9200)\n" };
  await page.route(new RegExp(`/api/labs/${LAB}$`), r => r.fulfill({ json: up }));
  await page.addInitScript(() => { window.__opened = []; window.open = (u, n) => { window.__opened.push([u, n]); return null; }; });
  await openLab(page, LAB);
  await page.waitForFunction(() => lab && lab.topo_up);
}

test("a Service page's workbook button opens the Service's own address", async ({ page }) => {
  await upWithPages(page);
  const b = page.locator(".panel.md .webbtn", { hasText: "Open Hubble UI" });
  await showInWorkbook(b);   // its section starts folded
  await expect(b).toBeEnabled();
  await expect(b).toHaveAttribute("title", /Service kube-system\/hubble-ui port 80 in monitor/);
  await b.click();
  // on localhost the page's *.localhost address, never the page port, so a fixed issuer URL works (#1485)
  expect(await page.evaluate(() => window.__opened)).toEqual([[HUBBLE.url, HUBBLE.window]]);
  await page.locator(".panel.md .webbtn", { hasText: "Open OpenSearch" }).click();
  expect((await page.evaluate(() => window.__opened))[1]).toEqual([SEARCH.url, SEARCH.window]);
});

test("the node window lists a Service page under the node that runs it", async ({ page }) => {
  await upWithPages(page);
  await page.evaluate(() => openNode("monitor"));
  const row = page.locator(".nodepanel .webpages");
  await expect(row.locator(".webbtn", { hasText: "Hubble UI" })).toHaveAttribute("data-node", "hubble-ui");
  await row.locator(".webbtn", { hasText: "Hubble UI" }).click();
  expect((await page.evaluate(() => window.__opened))[0][0]).toBe(HUBBLE.url);
});

// #1565: a lab that sets a page's origin as an OIDC issuer or redirect URI (${PYITE_WEB_ORIGIN_IDP_8080:=…} in
// its .clab.yml) is told http://<lab>--<node>--<port>.localhost:8081 on every OS, and the UI must open the
// page at exactly that origin, even when it was opened by the VM's name (Windows: pyite.mshome.net), where
// other pages get a page port. Windows reaches the .localhost name through the localhost relay (#1485).
test("a page whose origin the lab uses opens at that origin from any UI address", async ({ page }) => {
  await openLab(page, LAB);
  const IDP = { node: "idp", port: 8080, label: "Keycloak", path: "/realms/harbor/account", ref: "idp",
    url: "http://sso-web--idp--8080.localhost:8081/realms/harbor/account", window: "pyite-web-sso-web--idp--8080",
    fixed_origin: true };
  const urls = await page.evaluate(([idp, grafana]) => ({
    idpLocal: webUrl(idp, "localhost", "http:"), idpVm: webUrl(idp, "pyite.mshome.net", "http:"),
    grafanaVm: webUrl(grafana, "pyite.mshome.net", "http:"), grafanaLocal: webUrl(grafana, "localhost", "http:"),
  }), [IDP, { ...HUBBLE, alt_port: 8105 }]);
  const lab = new URL(IDP.url).origin;   // what the lab was told: PYITE_WEB_ORIGIN_IDP_8080
  expect(new URL(urls.idpLocal).origin).toBe(lab);
  expect(new URL(urls.idpVm).origin).toBe(lab);                       // never a page port
  expect(urls.idpVm).toBe(IDP.url);
  expect(urls.grafanaVm).toBe("http://pyite.mshome.net:8105/");       // other pages keep their page port there
  expect(urls.grafanaLocal).toBe(HUBBLE.url);
});
