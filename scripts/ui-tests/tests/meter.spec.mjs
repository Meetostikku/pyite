// The resource meter's follow-ups (ROADMAP §2): flow history on disk, captures, the This VM table, and the
// ⏺ capture count on the header pill (labctl/pyite/resources.py, labctl/ui/app.js).
import { test, expect, STP } from "./fixtures.mjs";

const snap = (live = []) => ({
  mem: { total_mb: 15956, used_mb: 9600, free_mb: 6356 }, disk: { total_gb: 115.2, used_gb: 70.8 }, ncpu: 12,
  pct: { mem: 60, cpu: 18, disk: 61 }, worst: { what: "disk", pct: 61 }, level: "ok", cpu: 18, size: "M", pyite_mb: 212, t: 1,
  labs: [{ id: STP, mem_mb: 410, cpu: 2.9, history_mb: 3.2, recorders: 1, live: live.length,
           nodes: [{ node: "sw1", kind: "frr", image: "", mem_mb: 120, cpu: 0 }] }],
  history: { running_mb: 3.2, stopped_mb: 472, stopped_labs: 412, counting: false, on_vm_disk: false },
  captures: { recorders: 1, live },
  vm: { mem_gb: 16, cpus: 12, disk_gb: 115, name: "pyite", tool: "lima", new_disk_gb: 60,
        sizes: [{ name: "S", mem_gb: 8, cpus: 4 }, { name: "M", mem_gb: 16, cpus: 8 }, { name: "L", mem_gb: 24, cpus: 12 },
                { name: "XL", mem_gb: 48, cpus: 24 }, { name: "XXL", mem_gb: 64, cpus: 32 }] },
});

test("the meter shows flow history, captures and the VM beside its size", async ({ page }) => {
  await page.route("**/api/resources", r => r.fulfill({ json: snap([{ lab: STP, node: "sw1", iface: "eth1", tool: "tshark" }]) }));
  await page.goto("/");
  const pill = page.locator("#resPill");
  await expect(pill.locator(".rcap")).toHaveText("⏺1");
  await expect(pill).toHaveAttribute("title", /1 live capture: sw1 eth1/);
  await pill.click();
  const pop = page.locator(".respop");
  await expect(pop.locator(".rsubrow")).toContainText("flow history 3 MB running labs · 472 MB stopped labs (412) · on the host's disk");
  await expect(pop).toContainText("Captures");
  await expect(pop).toContainText("1 live (sw1 eth1");
  await expect(pop).toContainText("1 recorder");
  const vm = pop.locator(".rvm table");
  await expect(vm.locator("th")).toHaveText(["This VM", "size M", "has now", "size L"]);
  await expect(vm.locator("tr").nth(2).locator("td")).toHaveText(["CPUs", "8", "12", "12"]);
  await expect(vm.locator("tr").nth(2).locator("td.more")).toHaveText("12");     // more than size M sets
  await expect(vm.locator("tr").nth(3).locator("td")).toHaveText(["disk", "60 GB*", "115 GB", "no change"]);
  await expect(pop.locator(".rvm")).toContainText("./vm/up.sh --size L");
  await expect(pop.locator(".rvm")).toContainText("limactl stop pyite; limactl edit pyite --disk 160; limactl start pyite");
  // a lab's row opens to its nodes, with its own history and captures
  await pop.locator(".rlab[data-id]").first().click();
  await expect(pop.locator(".rnodes")).toContainText("history 3 MB · 1 recorder · 1 live capture");
});

test("no live capture: no ⏺ on the pill; on Windows the hints are Multipass's", async ({ page }) => {
  const s = snap();
  s.vm = { ...s.vm, tool: "multipass", disk_gb: 60, cpus: 8 };
  s.history = { ...s.history, on_vm_disk: true };
  await page.route("**/api/resources", r => r.fulfill({ json: s }));
  await page.goto("/");
  await expect(page.locator("#resPill")).toContainText("MEM");
  await expect(page.locator("#resPill .rcap")).toHaveCount(0);
  await page.locator("#resPill").click();
  const pop = page.locator(".respop");
  await expect(pop.locator(".rsubrow")).toContainText("on this disk");
  await expect(pop.locator(".rvm td.more")).toHaveCount(0);
  await expect(pop.locator(".rvm")).toContainText("up.ps1 -Size L");
  await expect(pop.locator(".rvm")).toContainText("multipass stop pyite; multipass set local.pyite.disk=100G; multipass start pyite");
});
