// V4 Flow logs tab (labctl/pyite/tabs/cloud_flowlogs.py, ADR-0020) in the lab viewer. The test server runs no
// containers, so the lab is stood in as running and the provider's answers are the ones it really produced on the
// captured output of cloud-inspection-path (labctl/tests/fixtures/tabs/cloud_flowlogs/ui-answers.json, written by
// labctl/tests/test_tab_cloud_flowlogs.py::test_ui_answers_are_current).
import { readFileSync } from "node:fs";
import { test, expect } from "./fixtures.mjs";

const LAB = "cloud-inspection-path-flow-logs";
const A = JSON.parse(readFileSync(new URL("../../../labctl/tests/fixtures/tabs/cloud_flowlogs/ui-answers.json", import.meta.url)));

async function standIn(page, asked) {
  await page.route(`**/api/labs/${LAB}/startup`, r => r.fulfill({ json: { topo_up: true, running: true, job: null, nodes_up: [], bgp: {}, checks: [] } }));
  await page.route(`**/api/labs/${LAB}/flows`, r => r.fulfill({ json: [] }));
  await page.route(`**/api/labs/${LAB}/tabs`, r => r.fulfill({ json: { tabs: A.tabs } }));
  await page.route(`**/api/labs/${LAB}/tab/cloud-flowlogs*`, r => {
    const q = new URL(r.request().url()).searchParams;
    asked.push(Object.fromEntries(q));
    r.fulfill({ json: q.get("action") === "REJECT" ? A.reject : A.all });
  });
}

test("Flow logs: version 2 records newest first, the deciding rule recorded or derived, filters by action", async ({ page }) => {
  const asked = [];
  await standIn(page, asked);
  await page.goto(`/viewer.html#${LAB}`);
  const tab = page.locator('#vTabs button[data-tab="tab:cloud-flowlogs"]');
  await expect(tab).toHaveText("Flow logs");
  await tab.click();
  const P = page.locator('#vSideBody .ptab[data-p="cloud-flowlogs"]');
  // the columns are AWS's version 2 fields in order, and nothing else: the derived rule is a line of its own
  // toHaveText waits for the table; allTextContents() read it before it was drawn (#1977)
  await expect(P.locator(".pt-table th")).toHaveText(["version", "account-id", "interface-id", "srcaddr", "dstaddr", "srcport", "dstport",
    "protocol", "packets", "bytes", "start", "end", "action", "log-status"]);
  await expect(P.locator(".fl-key")).toContainText("not in the record");
  await expect(P.locator("tr.pt-row")).toHaveCount(A.all.rows.length);
  await expect(P.locator("tr.fl-dec").first()).toContainText(A.all.rows[0].cells.decided);
  await expect(P.locator("tr.fl-dec").first().locator(".fl-how")).toHaveText(A.all.rows[0].cells.how);
  // a REJECT's rule is the one the flow log reader recorded; an ACCEPT's allowing rule is derived
  const sg = P.locator("tr.fl-dec", { hasText: "no inbound rule allows it" }).first();
  await expect(sg.locator(".fl-how")).toHaveText("recorded");
  await expect(sg).toContainText("checked: web (sg-");
  await expect(P.locator("tr.fl-dec", { hasText: "inbound rule 100 allow" }).first().locator(".fl-how")).toHaveText("derived");
  await expect(P.locator("tr.pt-row").first().locator("td").nth(12)).toHaveText(A.all.rows[0].cells.action);
  await expect(P.locator(".pt-note").first()).toContainText("Newest first");
  await expect(P.locator(".pt-foot")).toContainText("every 10 s");
  // a network ACL REJECT opens its detail: the entry that decided, the router's counter, the recorded prefix
  const nacl = P.locator("tr.fl-dec", { hasText: "outbound rule * deny" }).first();
  await nacl.click();
  const open = P.locator("tr.pt-detail:not([hidden])");
  await expect(open).toContainText("no numbered entry matches");
  await expect(open).toContainText("log prefix (nacl:acl-");
  // the pickers: flow log, network interface, action
  await expect(P.locator('select[data-f="flowlog"] option')).toHaveCount(A.tabs[0].form[0].choices.length);
  await P.locator('select[data-f="action"]').selectOption("REJECT");
  await expect(P.locator("tr.pt-row")).toHaveCount(A.reject.rows.length);
  await expect(P.locator("tr.pt-row td:nth-child(13)")).toHaveText(A.reject.rows.map(() => "REJECT"));
  await expect(P.locator("tr.fl-dec .fl-how")).toHaveText(A.reject.rows.map(() => "recorded"));
  expect(asked.some(q => q.action === "REJECT")).toBeTruthy();
});
