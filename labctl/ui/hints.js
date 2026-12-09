// The UI's one tooltip, shared by the workspace, viewer, stage window, builder and pop-out windows.
// - Any control: data-tip="label" shows that label. An icon-only control also needs an aria-label in its
//   markup (screen readers); <button aria-label="Close" data-tip>✕</button> shows the aria-label, so the
//   text is written once.
// - Anything else with a title (or data-hint) shows a styled hint instead of the slow native tooltip: the
//   title moves to data-hint on first use, so the two never double up.
// - Dockview's drag/resize handles and tab close buttons get hints explaining what they do.
// Shown ~300 ms after the pointer rests on it or keyboard focus reaches it; hidden on leave, blur, click,
// Escape and scroll. Placed below the control (above when there's no room, beside it for a control as tall
// as the window), kept on screen and never over the control itself. Styles: .nf-hint in style.css.
"use strict";
(function () {
  const DELAY = 300, GAP = 6, EDGE = 8;
  // dockview parts and what they do
  const AUTO = [
    [".dv-default-tab-action", "Close this panel"],
    [".dv-split-view-container.dv-horizontal > .dv-sash-container > .dv-sash", "Drag to resize the panels left and right"],
    [".dv-split-view-container.dv-vertical > .dv-sash-container > .dv-sash", "Drag to resize the panels above and below"],
    [".dv-tab", "Drag to move this panel: drop on the edge of another panel to split it, or on a tab bar to stack it there · right-click for Float / New window"],
    [".dv-void-container", "Drag to move this whole group of tabs"],
    [".dv-resize-handle-top, .dv-resize-handle-bottom, .dv-resize-handle-left, .dv-resize-handle-right", "Drag to resize this floating window"],
    [".dv-resize-handle-topleft, .dv-resize-handle-topright, .dv-resize-handle-bottomleft, .dv-resize-handle-bottomright", "Drag to resize this floating window"],
  ];
  // shows no word: a glyph, an emoji or "Aa" (such a control needs an aria-label to be named)
  const iconOnly = el => { const t = (el.textContent || "").trim(); return !t || t === "Aa" || (t.length <= 4 && !/[\p{L}\p{N}]/u.test(t)); };
  const hintOf = el => {
    if (!el.getAttribute) return null;
    if (el.hasAttribute("data-tip")) {
      if (el.dataset.tip && !el.getAttribute("aria-label") && iconOnly(el)) el.setAttribute("aria-label", el.dataset.tip);
      return el.dataset.tip || el.getAttribute("aria-label") || null;
    }
    // take over native tooltips so they all behave the same (a title set later by the app replaces the old hint)
    if (el.getAttribute("title")) {
      el.dataset.hint = el.getAttribute("title");
      if (!el.getAttribute("aria-label") && iconOnly(el)) el.setAttribute("aria-label", el.dataset.hint);   // keep icon buttons named
      el.removeAttribute("title");
    }
    if (el.dataset && el.dataset.hint) return el.dataset.hint;
    for (const [sel, text] of AUTO) if (el.matches && el.matches(sel)) {
      if (sel === ".dv-default-tab-action" && !el.getAttribute("aria-label")) el.setAttribute("aria-label", text);
      return text;
    }
    return null;
  };
  const findTarget = el => {
    for (let n = el; n && n.nodeType === 1; n = n.parentElement) {
      const h = hintOf(n);
      if (h) return [n, h];
    }
    return [null, null];
  };

  // install(win): pop-out windows call this too, since each window has its own events and body
  function install(win) {
    const doc = win.document;
    if (doc.__nfHints) return;
    doc.__nfHints = true;
    let tip = null, timer = null, current = null;
    const hide = () => { clearTimeout(timer); timer = null; current = null; if (tip) tip.style.display = "none"; };
    const show = target => {
      const text = findTarget(target)[1];
      if (!text || !target.isConnected) return hide();
      if (!tip || !tip.isConnected) { tip = doc.createElement("div"); tip.className = "nf-hint"; tip.setAttribute("role", "tooltip"); doc.body.appendChild(tip); }
      tip.textContent = text;
      tip.style.display = "block"; tip.style.left = "0px"; tip.style.top = "0px";
      const r = target.getBoundingClientRect(), w = tip.offsetWidth, h = tip.offsetHeight, W = win.innerWidth, H = win.innerHeight;
      let left, top;
      if (r.bottom + GAP + h <= H - EDGE) top = r.bottom + GAP;          // below the control
      else if (r.top - GAP - h >= EDGE) top = r.top - GAP - h;           // no room: above it
      else {                                                             // as tall as the window: beside it
        top = Math.max(EDGE, Math.min(r.top + r.height / 2 - h / 2, H - h - EDGE));
        left = r.right + GAP + w <= W - EDGE ? r.right + GAP : Math.max(EDGE, r.left - GAP - w);
      }
      if (left === undefined) left = Math.max(EDGE, Math.min(r.left + r.width / 2 - w / 2, W - w - EDGE));
      tip.style.left = Math.round(left) + "px"; tip.style.top = Math.round(top) + "px";
    };
    const schedule = target => {
      if (target === current) return;
      hide();
      if (!target) return;
      current = target;
      timer = setTimeout(() => current === target && show(target), DELAY);
    };
    doc.addEventListener("mouseover", e => schedule(findTarget(e.target)[0]));
    doc.addEventListener("mousemove", e => { if (current) { const [t] = findTarget(e.target); if (t !== current) hide(); } });
    doc.addEventListener("mouseleave", hide);
    // keyboard focus (Tab), not a mouse click, shows the hint of the focused control
    doc.addEventListener("focusin", e => {
      let kb = true; try { kb = e.target.matches(":focus-visible"); } catch {}
      if (kb) schedule(findTarget(e.target)[0]);
    });
    doc.addEventListener("focusout", hide);
    // clicking, dragging, typing or scrolling means the hint has done its job
    for (const ev of ["mousedown", "dragstart", "wheel", "keydown"]) doc.addEventListener(ev, hide, true);
    win.addEventListener("scroll", hide, true);
    win.addEventListener("blur", hide);
  }

  window.NF_HINTS = {install};
  const go = () => install(window);
  if (document.body) go(); else document.addEventListener("DOMContentLoaded", go);
})();
