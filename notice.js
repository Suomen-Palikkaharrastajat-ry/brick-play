// A small notice at the top of the page, outside the Elm app (which may be
// the part that is in trouble): for the safe-mode start after a crash
// (`crash-guard.js`) and for lost graphics (`webgl-recovery.js`). One notice
// at a time; a new message replaces the old one. Without a document (tests,
// a broken page) it does nothing.

/** How long (ms) a notice without a button stays up. */
export const NOTICE_MS = 6000

export function createNotice(doc = globalThis.document, timers = globalThis) {
  let box = null
  let timer = null

  const clear = () => {
    if (timer !== null) timers.clearTimeout?.(timer)
    timer = null
    box?.remove?.()
    box = null
  }

  return {
    /** Show `message`; with `action` ({ label, onClick }) it stays until clicked. */
    show(message, action = null) {
      try {
        if (!doc?.body || !doc.createElement) return
        clear()
        box = doc.createElement('div')
        box.setAttribute('role', 'status')
        box.setAttribute('data-testid', 'page-notice')
        box.style.cssText =
          'position:fixed;top:max(12px,env(safe-area-inset-top));left:50%;transform:translateX(-50%);' +
          'z-index:2147483000;max-width:calc(100vw - 32px);padding:10px 14px;border-radius:12px;' +
          'background:rgba(5,19,29,0.92);color:#fff;font:600 14px/1.35 system-ui,sans-serif;' +
          'display:flex;gap:12px;align-items:center;box-shadow:0 4px 16px rgba(0,0,0,0.4)'
        const text = doc.createElement('span')
        text.textContent = String(message)
        box.appendChild(text)
        if (action) {
          const button = doc.createElement('button')
          button.type = 'button'
          button.textContent = String(action.label)
          button.style.cssText =
            'font:inherit;padding:6px 12px;border-radius:8px;border:0;background:#fac80a;color:#05131d;cursor:pointer'
          button.addEventListener('click', () => action.onClick?.())
          box.appendChild(button)
        } else {
          timer = timers.setTimeout?.(clear, NOTICE_MS) ?? null
        }
        doc.body.appendChild(box)
      } catch {
        // A notice is never worth breaking the page for.
      }
    },
    clear,
  }
}
