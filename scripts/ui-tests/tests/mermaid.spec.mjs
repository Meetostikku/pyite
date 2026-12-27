// Mermaid in the workbook: the vendored 11.4.1 is patched so an open link (A --- B) has no arrowhead (#1231);
// mermaid's destructEdgeType sent every type it didn't list, arrow_open included, to arrow_point.
import { test, expect } from "@playwright/test";

test("an open link (---) draws no arrowhead, an arrow (-->) does", async ({ page }) => {
  await page.goto("/");
  await page.waitForFunction(() => !!window.mermaid);
  const ends = await page.evaluate(async () => {
    mermaid.initialize({startOnLoad: false, securityLevel: "strict"});
    const {svg} = await mermaid.render("t1231", "flowchart LR\n  A --- B\n  B --> C\n  C <--> D");
    const d = new DOMParser().parseFromString(svg, "image/svg+xml");
    return [...d.querySelectorAll("path.flowchart-link")].map(p => [p.getAttribute("marker-start") || "", p.getAttribute("marker-end") || ""]);
  });
  expect(ends).toHaveLength(3);
  expect(ends[0][1], "A --- B: no arrowhead").not.toMatch(/point/);
  expect(ends[1][1], "B --> C: an arrowhead").toMatch(/pointEnd/);
  expect(ends[2][0], "C <--> D: arrowheads at both ends").toMatch(/pointStart/);
  expect(ends[2][1]).toMatch(/pointEnd/);
});

// #1418: a label that starts like a Markdown list or quote rendered as "Unsupported markdown: list".
test("labels that start like a list or quote render as text (#1418)", async ({ page }) => {
  await page.goto("/");
  await page.waitForFunction(() => !!window.mermaid);
  const out = await page.evaluate(async () => {
    mermaid.initialize({startOnLoad: false, securityLevel: "strict"});
    const labels = ["1. Failure<br/>detection", "2) eBGP<br/>promoted", "1. reproduce and measure",
                    "> 18 KB (Kmax)", "+ create, ~ change, - destroy", "10.0.0.1 is the gateway"];
    const res = [];
    for (const [i, l] of labels.entries()) {
      const {svg} = await mermaid.render("t1418_" + i, mmdSafe(`flowchart TD\n  A["${l}"] -->|"> max"| B["x"]`));
      // text/html: mermaid writes <br> unclosed inside its labels, which an XML parse cuts off at
      const d = new DOMParser().parseFromString(svg, "text/html");
      res.push({l, text: [...d.querySelectorAll("foreignObject")].map(f => f.textContent).join(" | ")});
    }
    return res;
  });
  for (const {l, text} of out) {
    expect(text, l).not.toContain("Unsupported markdown");
    expect(text, l).toContain(l.replace("<br/>", ""));
  }
  expect(out[5].text).toContain("> max");
});
