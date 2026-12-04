/** Styles for the in-page video button (inside a shadow root). Liquid glass, dark so that it reads over any video. */
export const VIDEO_BUTTON_CSS = `
:host { all: initial; }
* { box-sizing: border-box; }
.wrap {
  position: fixed; top: 0; left: 0;
  font: 500 12.5px/1.2 ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
  color: #f3f5fb;
  opacity: 0; transform: translate3d(var(--x, 0px), var(--y, 0px), 0) scale(.94);
  transform-origin: top right;
  transition: opacity .16s ease, transform .16s cubic-bezier(.2,.9,.3,1.2);
  pointer-events: none;
  -webkit-font-smoothing: antialiased;
}
.wrap.show { opacity: 1; transform: translate3d(var(--x, 0px), var(--y, 0px), 0) scale(1); }
.wrap.show .pill, .wrap.show .dismiss, .wrap.show .menu { pointer-events: auto; }
.controls { display: flex; align-items: center; gap: 4px; }
.glass {
  background: rgba(34,36,46,.68);
  -webkit-backdrop-filter: blur(20px) saturate(180%);
  backdrop-filter: blur(20px) saturate(180%);
  border: 1px solid rgba(255,255,255,.28);
  box-shadow: 0 6px 18px rgba(0,0,0,.3), 0 1px 0 rgba(255,255,255,.35) inset;
}
.pill {
  display: inline-flex; align-items: center; gap: 7px;
  height: 34px; padding: 0 12px 0 10px; border-radius: 999px;
  cursor: pointer; color: inherit; font: inherit; letter-spacing: .01em;
  outline: none; user-select: none; white-space: nowrap;
  transition: background .15s ease, border-color .15s ease, box-shadow .15s ease;
}
.dismiss {
  display: inline-grid; place-items: center;
  width: 34px; height: 34px; padding: 0; border-radius: 50%;
  color: inherit; cursor: pointer;
}
.pill:hover, .pill[aria-expanded="true"], .dismiss:hover {
  border-color: rgba(255,255,255,.42);
  background: rgba(52,55,70,.76);
}
.pill:focus-visible, .dismiss:focus-visible {
  outline: 2px solid #64a8ff; outline-offset: 2px;
}
.pill .label { font-weight: 600; }
.pill .chev { opacity: .7; display: inline-flex; transition: transform .15s ease; }
.pill[aria-expanded="true"] .chev { transform: rotate(180deg); }
.pill.done { border-color: rgba(79,224,163,.55); }
.pill.err { border-color: rgba(255,107,139,.6); }
.prism-mark { display: block; }
.menu {
  position: absolute; left: var(--menu-x); top: calc(100% + 6px);
  width: var(--menu-width); max-height: var(--menu-height); overflow: auto;
  border-radius: 20px; padding: 6px; background: rgba(28,30,38,.8);
  display: none;
  scrollbar-width: thin; scrollbar-color: rgba(255,255,255,.25) transparent;
}
.menu.open { display: block; animation: pop .14s ease-out; }
.menu.up { top: auto; bottom: calc(100% + 6px); }
@keyframes pop { from { opacity: 0; transform: translateY(-4px); } to { opacity: 1; transform: none; } }
.head { display: flex; align-items: center; gap: 8px; padding: 6px 8px 8px; border-bottom: 1px solid rgba(255,255,255,.08); margin-bottom: 4px; }
.head .t { flex: 1; min-width: 0; font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.head .src { font-size: 11px; color: rgba(243,245,251,.5); }
.group { padding: 8px 8px 4px; font-size: 11px; font-weight: 600; color: rgba(243,245,251,.55); }
.item {
  display: flex; align-items: center; gap: 10px; width: 100%;
  padding: 8px; border: 0; border-radius: 14px; background: transparent;
  color: inherit; font: inherit; text-align: left; cursor: pointer;
}
.item:hover, .item:focus-visible { background: rgba(255,255,255,.09); outline: none; }
.item .ic { flex: none; display: inline-flex; color: #64a8ff; }
.item .tx { flex: 1; min-width: 0; }
.item .l { display: block; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.item .d { display: block; margin-top: 2px; font-size: 11px; color: rgba(243,245,251,.55); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.item .go { opacity: 0; color: #64a8ff; display: inline-flex; transition: opacity .12s; }
.item:hover .go { opacity: 1; }
.note { margin: 4px; padding: 8px 10px; border-radius: 14px; font-size: 11.5px; line-height: 1.4; color: #ffd9a8; background: rgba(255,170,60,.10); border: 1px solid rgba(255,170,60,.18); }
.empty, .loading { padding: 14px 10px; color: rgba(243,245,251,.65); display: flex; align-items: center; gap: 10px; }
.spin { width: 16px; height: 16px; border-radius: 50%; border: 2px solid rgba(255,255,255,.18); border-top-color: #64a8ff; animation: r .7s linear infinite; }
@keyframes r { to { transform: rotate(360deg); } }
/* Compact (#215): a small round Prism button; its close button shows on hover, as a badge. */
.wrap.compact .controls { position: relative; }
.wrap.compact .pill { width: 34px; height: 34px; padding: 0; gap: 0; justify-content: center; }
.wrap.compact .pill .label, .wrap.compact .pill .chev { display: none; }
.wrap.compact .prism-mark { width: 20px; height: 20px; }
.wrap.compact .dismiss {
  position: absolute; top: -6px; left: -6px; width: 18px; height: 18px;
  opacity: 0; transform: scale(.7); transition: opacity .12s ease, transform .12s ease;
}
.wrap.compact .dismiss svg { width: 11px; height: 11px; }
.wrap.compact .controls:hover .dismiss, .wrap.compact .dismiss:focus-visible { opacity: 1; transform: none; }
.wrap.compact .pill.done { box-shadow: 0 6px 18px rgba(0,0,0,.3), 0 0 0 3px rgba(79,224,163,.35); }
.wrap.compact .pill.err { box-shadow: 0 6px 18px rgba(0,0,0,.3), 0 0 0 3px rgba(255,107,139,.38); }
@media (prefers-reduced-motion: reduce) { .wrap, .menu.open { transition: none; animation: none; } }
`;
