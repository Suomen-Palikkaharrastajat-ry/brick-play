// Lost WebGL contexts on the canvases that cannot restore themselves
// (webgl-recovery.js): the loss is preventDefault'ed and the page reloads,
// once shown, as often as the crash guard allows; past that the notice
// offers a reload button. A canvas marked as restoring itself and
// released (detached) canvases are left alone.

import { test } from 'node:test'
import assert from 'node:assert/strict'
import { RELOAD_DELAY_MS, initWebglRecovery, needsRecovery } from '../webgl-recovery.js'
import { createNotice } from '../notice.js'

function canvas({ connected = true, recovery = null } = {}) {
  return {
    tagName: 'CANVAS',
    isConnected: connected,
    getAttribute: (name) => (name === 'data-webgl-recovery' ? recovery : null),
  }
}

function lostEvent(target) {
  return {
    target,
    defaultPrevented: false,
    preventDefault() {
      this.defaultPrevented = true
    },
  }
}

function setup({ allowed = true, hidden = false, language } = {}) {
  const docListeners = {}
  const doc = {
    hidden,
    documentElement: { lang: 'en' },
    addEventListener: (type, fn) => ((docListeners[type] ??= new Set()).add(fn)),
    removeEventListener: (type, fn) => docListeners[type]?.delete(fn),
  }
  const shown = []
  const notice = { show: (message, action) => shown.push({ message, action }) }
  const timeouts = []
  let reloads = 0
  let asked = 0
  const guard = {
    requestRecoveryReload: () => {
      asked += 1
      return allowed
    },
  }
  let registered = null
  const win = {
    addEventListener: (type, fn, capture) => {
      if (type === 'webglcontextlost' && capture) registered = fn
    },
  }
  const onLost = initWebglRecovery({
    guard,
    win,
    doc,
    timers: { setTimeout: (fn, ms) => timeouts.push({ fn, ms }) },
    reload: () => {
      reloads += 1
    },
    notice,
    ...(language ? { language } : {}),
  })
  const runTimers = () => timeouts.splice(0).forEach((t) => t.fn())
  const fireDoc = (type) => [...(docListeners[type] ?? [])].forEach((fn) => fn())
  return { onLost, registered: () => registered, doc, shown, timeouts, runTimers, fireDoc, reloads: () => reloads, asked: () => asked }
}

test('only a shown canvas that does not restore itself needs recovery', () => {
  assert.equal(needsRecovery(canvas()), true)
  assert.equal(needsRecovery(canvas({ recovery: 'self' })), false)
  assert.equal(needsRecovery(canvas({ connected: false })), false)
  assert.equal(needsRecovery({ tagName: 'DIV' }), false)
  assert.equal(needsRecovery(null), false)
})

test('it listens in the capture phase (the event does not bubble)', () => {
  const s = setup()
  assert.equal(s.registered(), s.onLost)
})

test('a lost building canvas context is kept and the page reloads', () => {
  const s = setup()
  const event = lostEvent(canvas())
  s.onLost(event)
  assert.equal(event.defaultPrevented, true)
  assert.equal(s.shown.length, 1)
  assert.equal(s.shown[0].action, undefined)
  assert.equal(s.timeouts[0].ms, RELOAD_DELAY_MS)
  s.runTimers()
  assert.equal(s.reloads(), 1)
})

test('a second loss before the reload does not stack another', () => {
  const s = setup()
  s.onLost(lostEvent(canvas()))
  s.onLost(lostEvent(canvas()))
  assert.equal(s.asked(), 1)
  s.runTimers()
  assert.equal(s.reloads(), 1)
})

test('a self-restoring canvas and released canvases are left alone', () => {
  const s = setup()
  const self = lostEvent(canvas({ recovery: 'self' }))
  const released = lostEvent(canvas({ connected: false }))
  s.onLost(self)
  s.onLost(released)
  assert.equal(self.defaultPrevented, false)
  assert.equal(released.defaultPrevented, false)
  assert.equal(s.asked(), 0)
  assert.equal(s.shown.length, 0)
})

test('a page out of sight waits until it is shown again', () => {
  const s = setup({ hidden: true })
  s.onLost(lostEvent(canvas()))
  assert.equal(s.asked(), 0)
  s.fireDoc('visibilitychange')
  assert.equal(s.asked(), 0, 'still hidden')
  s.doc.hidden = false
  s.fireDoc('visibilitychange')
  assert.equal(s.asked(), 1)
  s.runTimers()
  assert.equal(s.reloads(), 1)
  s.fireDoc('visibilitychange')
  assert.equal(s.asked(), 1, 'the listener is gone')
})

test('past the reload budget it offers a button instead of looping', () => {
  const s = setup({ allowed: false })
  s.onLost(lostEvent(canvas()))
  assert.equal(s.timeouts.length, 0)
  assert.equal(s.reloads(), 0)
  assert.equal(s.shown.length, 1)
  assert.equal(s.shown[0].action.label, 'Reload')
  s.shown[0].action.onClick()
  assert.equal(s.reloads(), 1)
})

test('the notice follows the page language it is given (Finnish by default)', () => {
  const fi = setup({ allowed: false, language: () => 'fi' })
  fi.onLost(lostEvent(canvas()))
  assert.equal(fi.shown[0].action.label, 'Lataa uudelleen')
  const broken = setup({ allowed: false, language: () => {
    throw new Error('no storage')
  } })
  broken.onLost(lostEvent(canvas()))
  assert.equal(broken.shown[0].action.label, 'Lataa uudelleen')
})

test('without a document the notice does nothing', () => {
  const notice = createNotice(undefined)
  assert.doesNotThrow(() => notice.show('hello'))
  assert.doesNotThrow(() => notice.clear())
})

test('the notice replaces the previous one and a plain one times out', () => {
  const appended = []
  const element = () => {
    const el = {
      style: {},
      children: [],
      setAttribute() {},
      appendChild(c) {
        this.children.push(c)
      },
      addEventListener(type, fn) {
        this.onclick = fn
      },
      remove() {
        appended.splice(appended.indexOf(el), 1)
      },
    }
    return el
  }
  const doc = { body: { appendChild: (el) => appended.push(el) }, createElement: element }
  const timeouts = []
  const notice = createNotice(doc, { setTimeout: (fn) => timeouts.push(fn) || timeouts.length, clearTimeout() {} })
  notice.show('one')
  notice.show('two', { label: 'Go', onClick() {} })
  assert.equal(appended.length, 1)
  assert.equal(appended[0].children[0].textContent, 'two')
  notice.show('three')
  timeouts.at(-1)()
  assert.equal(appended.length, 0)
})
