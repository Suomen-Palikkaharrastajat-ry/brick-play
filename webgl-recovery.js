// Recovery for a lost WebGL context on the building canvas (the shared
// `Viewport` of brick-frame-viewport). Phones lose the context under memory
// pressure or when the page goes to the background. elm-explorations/webgl
// keeps the programs and buffers of the old context, so a restored context
// would stay blank; the only clean way back is a fresh page. The page link
// (`#b/...`, kept in sync with every change) holds the build, and a live
// view or building room link joins the room again, so a reload comes back
// on the same build.
//
// A canvas marked `data-webgl-recovery="self"` restores itself (none in
// Brick Play yet) and a canvas no longer on the page is not shown any more.
// Both are left alone.
//
// A reload is only made while the page is shown, and at most
// `MAX_RELOADS` times in `RELOAD_WINDOW_MS` (`crash-guard.js`), so a phone
// that loses the context on every load does not reload forever: past that,
// the notice offers a reload button instead.

import { createNotice } from './notice.js'

export const SELF_RECOVERY_ATTRIBUTE = 'data-webgl-recovery'

/** Delay (ms) between the notice and the reload, so the player can read it. */
export const RELOAD_DELAY_MS = 1200

/** Whether a lost context on `canvas` is ours to recover. */
export function needsRecovery(canvas) {
  try {
    if (!canvas || canvas.tagName !== 'CANVAS') return false
    if (canvas.isConnected === false) return false
    return canvas.getAttribute?.(SELF_RECOVERY_ATTRIBUTE) !== 'self'
  } catch {
    return false
  }
}

const TEXT = {
  fi: {
    reloading: 'Grafiikka katosi – sivu ladataan uudelleen…',
    stuck: 'Grafiikka katosi. Lataa sivu uudelleen.',
    button: 'Lataa uudelleen',
  },
  en: {
    reloading: 'The graphics were lost – reloading…',
    stuck: 'The graphics were lost. Reload the page.',
    button: 'Reload',
  },
}

/**
 * Listen for lost contexts. `guard` is the crash guard (its
 * `requestRecoveryReload` decides whether a reload is allowed); `language`
 * gives the page's language ('fi' or 'en') for the notice. Returns the
 * handler, for tests.
 */
export function initWebglRecovery({
  guard,
  win = globalThis,
  doc = globalThis.document,
  timers = globalThis,
  reload = () => win.location?.reload(),
  notice = createNotice(doc),
  language = () => doc?.documentElement?.lang,
} = {}) {
  let pending = false
  const text = () => {
    let lang = ''
    try {
      lang = String(language())
    } catch {
      // Unknown language: Finnish, the default.
    }
    return lang.startsWith('en') ? TEXT.en : TEXT.fi
  }

  const recover = () => {
    if (guard?.requestRecoveryReload?.()) {
      notice.show(text().reloading)
      timers.setTimeout(reload, RELOAD_DELAY_MS)
    } else {
      notice.show(text().stuck, { label: text().button, onClick: reload })
    }
  }

  const onLost = (event) => {
    if (!needsRecovery(event?.target)) return
    // Let the browser keep the canvas; the fresh page draws on a new one.
    event.preventDefault?.()
    if (pending) return
    pending = true
    if (doc?.hidden) {
      // Out of sight (the usual case on a phone): recover once it is back.
      const onVisible = () => {
        if (doc.hidden) return
        doc.removeEventListener('visibilitychange', onVisible)
        recover()
      }
      doc.addEventListener('visibilitychange', onVisible)
    } else {
      recover()
    }
  }

  try {
    // The event does not bubble: listen in the capture phase.
    win?.addEventListener?.('webglcontextlost', onLost, true)
  } catch {
    // No recovery; the canvas just stays blank as before.
  }
  return onLost
}
