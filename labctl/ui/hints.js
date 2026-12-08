// Quick hover hints, shared by the workspace, builder and pop-out windows.
// Any element with a title (or data-hint) shows a styled hint after a short delay instead of the slow native
// tooltip, and dockview's drag/resize handles get hints explaining what dragging them does.
"use strict";
(function () {
  const DELAY = 350;
  // dockview parts and what dragging them does
  const AUTO = [
    [".dv-split-view-container.dv-horizontal > .dv-sash-container > .dv-sash", "Drag to resize the panels left and right"],
    [".dv-split-view-container.dv-vertical > .dv-sash-container > .dv-sash", "Drag to resize the panels above and below"],
    [".dv-tab", "Drag to move this panel: drop on the edge of another panel to split it, or on a tab bar to stack it there · right-click for Float / New window"],
    [".dv-void-container", "Drag to move this whole group of tabs"],
    [".dv-resize-handle-top, .dv-resize-handle-bottom, .dv-resize-handle-left, .dv-resize-handle-right", "Drag to resize this floating window"],
    [".dv-resize-handle-topleft, .dv-resize-handle-topright, .dv-resize-handle-bottomleft, .dv-resize-handle-bottomright", "Drag to resize this floating window"],
  ];
  const hintOf = el => {
    // take over native tooltips so they all behave the same (a title set later by the app replaces the old hint)
    if (el.getAttribute && el.getAttribute("title")) {
      el.dataset.hint = el.getAttribute("title");
      if (!el.getAttribute("aria-label") && !el.textContent.trim()) el.setAttribute("aria-label", el.dataset.hint);   // keep icon buttons named
      el.removeAttribute("title");
    }
    if (el.dataset && el.dataset.hint) return el.dataset.hint;
    for (const [sel, text] of AUTO) if (el.matches && el.matches(sel)) return text;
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
    const show = (target, text, x, y) => {
      if (!tip) { tip = doc.createElement("div"); tip.className = "nf-hint"; doc.body.appendChild(tip); }
      tip.textContent = text;
      tip.style.display = "block";
      const r = target.getBoundingClientRect(), w = tip.offsetWidth, h = tip.offsetHeight;
      // below the pointer, kept on screen
      let left = Math.min(Math.max(8, x - w / 2), win.innerWidth - w - 8);
      let top = y + 18;
      if (top + h > win.innerHeight - 8) top = Math.max(8, r.top - h - 8);
      tip.style.left = left + "px"; tip.style.top = top + "px";
    };
    doc.addEventListener("mouseover", e => {
      const [target, text] = findTarget(e.target);
      if (target === current) return;
      hide();
      if (!target) return;
      current = target;
      const {clientX: x, clientY: y} = e;
      timer = setTimeout(() => current === target && show(target, text, x, y), DELAY);
    });
    doc.addEventListener("mousemove", e => { if (current && timer) { const [t] = findTarget(e.target); if (t !== current) hide(); } });
    // dragging or clicking means the hint has done its job
    for (const ev of ["mousedown", "dragstart", "wheel", "keydown"]) doc.addEventListener(ev, hide, true);
    doc.addEventListener("mouseleave", hide);
  }

  window.NF_HINTS = {install};
  const go = () => install(window);
  if (document.body) go(); else document.addEventListener("DOMContentLoaded", go);
})();
