// Brick Club (`kerhotila.palikkaharrastajat.fi`) integration helpers for Brick Play:
//   - Inherits visitor nickname & locale from `?name=` / `brick-club:visitor-context`
//   - Reports active live-broadcast, reverse-grid, and competition sessions
//   - Provides an embedded "Vie Kerhotilaan" carry-build button & bridge

import {
  isAllowedClubOrigin,
  normalizeCarriedHash,
  postCarryBuildToClub,
  postClubSessionState,
  readClubVisitorFromUrl,
  setupClubVisitorListener,
} from './vendor/brick-studio/packages/brick-frame-game/runtime/club-bridge.js'

/**
 * Determine whether Brick Play is currently embedded inside a Brick Club iframe.
 */
export function isEmbeddedInClub(win = globalThis.window, doc = globalThis.document) {
  if (!win || !win.parent || win.parent === win) return false
  if (readClubVisitorFromUrl(win).embedded) return true
  const referrer = typeof doc?.referrer === 'string' ? doc.referrer : ''
  if (!referrer) return false
  try {
    return isAllowedClubOrigin(new URL(referrer).origin)
  } catch {
    return false
  }
}

/**
 * Resolve the initial player name for Brick Play, preferring a Kerhotila
 * visitor name when embedded or when no local name is saved yet.
 */
export function resolveInitialPlayerName({
  storedName = '',
  win = globalThis.window,
  doc = globalThis.document,
} = {}) {
  const fromUrl = readClubVisitorFromUrl(win).name
  if (fromUrl && (isEmbeddedInClub(win, doc) || !String(storedName || '').trim())) {
    return fromUrl
  }
  return storedName || null
}

/**
 * Create a lightweight Brick Club integration controller for Brick Play.
 */
export function createPlayClubBridge({
  win = globalThis.window,
  doc = globalThis.document,
  language = 'fi',
  onVisitorName = () => {},
} = {}) {
  const embedded = isEmbeddedInClub(win, doc)
  let latestHash = normalizeCarriedHash(win?.location?.hash ?? '') || ''
  let carryButton = null
  let feedbackTimer = null
  let currentLang = language === 'en' ? 'en' : 'fi'

  const labelIdle = () => (currentLang === 'en' ? 'Carry to Club' : 'Vie Kerhotilaan')
  const labelDone = () => (currentLang === 'en' ? 'Carried ✓' : 'Mukana ✓')

  function updateButtonVisibility() {
    if (!carryButton) return
    carryButton.hidden = !latestHash
  }

  function triggerCarry(overrideHash = '', title = '') {
    const hash = normalizeCarriedHash(overrideHash || latestHash || win?.location?.hash || '')
    if (!hash) return false
    latestHash = hash
    const sent = postCarryBuildToClub(
      {
        game: 'play',
        hash,
        title: title || (currentLang === 'en' ? 'Brick Play Build' : 'Rakennelma'),
      },
      { win, doc },
    )
    if (sent && carryButton) {
      carryButton.textContent = labelDone()
      if (feedbackTimer) clearTimeout(feedbackTimer)
      feedbackTimer = setTimeout(() => {
        if (carryButton) carryButton.textContent = labelIdle()
      }, 2200)
    }
    return sent
  }

  function mountCarryButton() {
    if (!embedded || !doc || typeof doc.createElement !== 'function' || !doc.body) return
    if (carryButton) return
    const btn = doc.createElement('button')
    btn.type = 'button'
    btn.setAttribute('data-club-carry-button', 'true')
    btn.textContent = labelIdle()
    btn.style.position = 'fixed'
    btn.style.right = '14px'
    btn.style.bottom = '14px'
    btn.style.zIndex = '45'
    btn.style.padding = '8px 14px'
    btn.style.borderRadius = '999px'
    btn.style.border = '1px solid rgba(255,255,255,0.28)'
    btn.style.background = '#237841'
    btn.style.color = '#FFFFFF'
    btn.style.fontFamily = 'Outfit, system-ui, sans-serif'
    btn.style.fontWeight = '700'
    btn.style.fontSize = '13px'
    btn.style.boxShadow = '0 4px 14px rgba(5,19,29,0.32)'
    btn.style.cursor = 'pointer'
    btn.hidden = !latestHash
    btn.addEventListener('click', () => {
      triggerCarry()
    })
    doc.body.appendChild(btn)
    carryButton = btn
  }

  const stopVisitorListener = setupClubVisitorListener(
    (ctx) => {
      if (ctx.lang) {
        currentLang = ctx.lang === 'en' ? 'en' : 'fi'
        if (carryButton) carryButton.textContent = labelIdle()
      }
      if (ctx.name) {
        onVisitorName(ctx.name)
      }
    },
    { win },
  )

  if (embedded) {
    mountCarryButton()
  }

  return {
    embedded,
    setBuildHash(rawHash) {
      const normalized = normalizeCarriedHash(rawHash)
      if (!normalized) return
      latestHash = normalized
      updateButtonVisibility()
    },
    carryBuild: triggerCarry,
    reportSession(session) {
      if (!embedded) return false
      return postClubSessionState({ game: 'play', ...session }, { win, doc })
    },
    destroy() {
      stopVisitorListener()
      if (feedbackTimer) clearTimeout(feedbackTimer)
      if (carryButton && typeof carryButton.remove === 'function') {
        carryButton.remove()
      }
      carryButton = null
    },
  }
}
