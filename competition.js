// Competition ("Kisa") client: a plain WebSocket to the notes/signaling
// CompetitionRoom Durable Object (docs/plans/competition-mode.md §3), plus the
// `POST /competition/create` call. The server is authoritative for seats, the
// clock, the starter kit and the accepted builds; this module only keeps one
// socket alive, joins or spectates, and paces what a participant sends.
//
// Everything the browser provides (WebSocket, timers, clock, storage, crypto,
// fetch) is injectable so tests/competition.test.mjs can drive it with fakes.

export const PLAYER_NAME_KEY = 'brickplay.playerName'
export const tokenKey = (roomId) => `brickplay.game.${roomId}.token`
export const hostKeyKey = (roomId) => `brickplay.game.${roomId}.host`

export const MODEL_INTERVAL_MS = 3000
export const THUMB_INTERVAL_MS = 15000
export const PING_INTERVAL_MS = 25000
export const RECONNECT_MIN_MS = 1000
export const RECONNECT_MAX_MS = 15000
export const RATE_LIMIT_BACKOFF_MS = 10000
// The server answers an over-limit WebSocket upgrade with HTTP 429, which the
// browser only sees as a failed connection: after this many connections in a
// row that never got a `welcome`, wait as long as after a 4029 close.
export const QUICK_FAILURES_BEFORE_SLOWDOWN = 3
// A socket may send only 3 frames before it has joined; after two `join`s on
// one socket, a further name goes out on a fresh connection.
const MAX_JOINS_PER_SOCKET = 2
// After `not_started` a frame is sent again when the server's start has
// passed (plus a margin), but at least once a minute.
export const NOT_STARTED_MARGIN_MS = 100
export const NOT_STARTED_MAX_RETRY_MS = 60000
export const MAX_THUMB_CHARS = 60000
export const MAX_MODEL_CHARS = 40000
export const EXTEND_MAX_MINUTES = 10
// Phase 2 stage: the views the host can put on the projector, and the
// spotlight's auto-rotation intervals (competition-phase2.md §2.2, E2).
export const STAGE_VIEWS = ['grid', 'spotlight']
export const SPOTLIGHT_INTERVALS = [8000, 15000, 30000]

const ROOM_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'
const B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'

// Close codes after which reconnecting would be wrong: replaced by another
// tab of the same seat, kicked, unknown room, too many spectators, purged.
const FINAL_CLOSE_CODES = new Map([
  [4001, 'replaced'],
  [4003, 'kicked'],
  [4004, 'not_found'],
  [4008, 'full_spectators'],
  [1001, 'purged'],
])

/** Standard padded base64 of a byte array (Array, Uint8Array). */
export function bytesToBase64(bytes) {
  let out = ''
  const n = bytes.length
  for (let i = 0; i < n; i += 3) {
    const a = bytes[i] & 0xff
    const b = i + 1 < n ? bytes[i + 1] & 0xff : 0
    const c = i + 2 < n ? bytes[i + 2] & 0xff : 0
    const triple = (a << 16) | (b << 8) | c
    out += B64[(triple >> 18) & 63] + B64[(triple >> 12) & 63]
    out += i + 1 < n ? B64[(triple >> 6) & 63] : '='
    out += i + 2 < n ? B64[triple & 63] : '='
  }
  return out
}

/** Bytes of standard (or URL-safe) base64, as a plain number array; [] when invalid. */
export function base64ToBytes(b64) {
  if (typeof b64 !== 'string') return []
  const clean = b64.replace(/-/g, '+').replace(/_/g, '/').replace(/=+$/, '')
  if (!/^[A-Za-z0-9+/]*$/.test(clean) || clean.length % 4 === 1) return []
  const out = []
  let buffer = 0
  let bits = 0
  for (const ch of clean) {
    buffer = (buffer << 6) | B64.indexOf(ch)
    bits += 6
    if (bits >= 8) {
      bits -= 8
      out.push((buffer >> bits) & 0xff)
    }
  }
  return out
}

function randomBytes(cryptoObj, n) {
  const bytes = new Uint8Array(n)
  cryptoObj.getRandomValues(bytes)
  return bytes
}

/** A 32-character base64url random token (24 random bytes). */
export function randomToken(cryptoObj = globalThis.crypto) {
  return bytesToBase64(randomBytes(cryptoObj, 24)).replace(/\+/g, '-').replace(/\//g, '_')
}

/** A 7-character room id from the unambiguous alphabet. */
export function randomRoomId(cryptoObj = globalThis.crypto) {
  return Array.from(randomBytes(cryptoObj, 7), (b) => ROOM_ALPHABET[b % ROOM_ALPHABET.length]).join('')
}

/** The competition WebSocket URL for a signaling base URL. */
export function competitionSocketUrl(signalingUrl, roomId) {
  const base = String(signalingUrl).replace(/\/+$/, '').replace(/^http/i, 'ws')
  return `${base}/competition/${encodeURIComponent(roomId)}`
}

function storageGet(storage, key) {
  try {
    return storage?.getItem(key) ?? null
  } catch {
    return null
  }
}

function storageSet(storage, key, value) {
  try {
    storage?.setItem(key, value)
  } catch {
    // Storage unavailable (private window): the seat lasts for this page only.
  }
}

function storageRemove(storage, key) {
  try {
    storage?.removeItem(key)
  } catch {
    // ignore
  }
}

/**
 * A thumbnail data URL from a 2D canvas: WebP at 0.5 then 0.35, or, when the
 * browser cannot encode WebP (Safari/iOS hand back PNG, which the server
 * refuses), JPEG at 0.6 then 0.4. `null` when nothing fits in 60000 chars.
 */
const COMPETITION_HASH =
  /^#\/game\/([A-Za-z0-9]{4,16})(?:\/(watch|host)(?:\/([A-Za-z0-9_-]{22,64}))?)?(?:\/.*)?$/

/**
 * Read a competition route (docs/plans/competition-mode.md §2):
 *
 * - `#/game/ROOM` (any trailing `/b/...` ignored): participant.
 * - `#/game/ROOM/watch`: spectator. Never authenticates as host, not even in
 *   the browser that created the competition and holds its host key.
 * - `#/game/ROOM/host/KEY`: host. The key is stored on this device
 *   (`hostKeyKey(ROOM)`) and `rewriteHash` is `#/game/ROOM/host`, so the key
 *   leaves the address bar and the history.
 * - `#/game/ROOM/host`: host with the key stored on this device; without one
 *   the role is `hostMissing` (a spectator told to open the host link).
 *
 * Returns `null` for other hashes, else `{ roomId, role, hostKey, rewriteHash }`
 * with `role` one of `participant`, `spectator`, `host`, `hostMissing`.
 */
export function competitionRoute(hash, storage = globalThis.localStorage) {
  const match = String(hash || '').match(COMPETITION_HASH)
  if (!match) return null
  const roomId = match[1].toUpperCase()
  if (!match[2]) return { roomId, role: 'participant', hostKey: null, rewriteHash: null }
  if (match[2] === 'watch') return { roomId, role: 'spectator', hostKey: null, rewriteHash: null }
  const urlKey = match[3] || null
  // Storage unavailable: a key from the link still works for this page.
  if (urlKey) storageSet(storage, hostKeyKey(roomId), urlKey)
  const hostKey = urlKey || storageGet(storage, hostKeyKey(roomId)) || null
  return {
    roomId,
    role: hostKey ? 'host' : 'hostMissing',
    hostKey,
    rewriteHash: urlKey ? `#/game/${roomId}/host` : null,
  }
}

export function encodeThumbnail(canvas) {
  const attempts = [
    ['image/webp', 0.5],
    ['image/webp', 0.35],
    ['image/jpeg', 0.6],
    ['image/jpeg', 0.4],
  ]
  for (const [type, quality] of attempts) {
    let url
    try {
      url = canvas.toDataURL(type, quality)
    } catch {
      continue
    }
    if (typeof url === 'string' && url.startsWith(`data:${type};base64,`) && url.length <= MAX_THUMB_CHARS) return url
  }
  return null
}

/** A server message as the Elm side wants it: payload base64 → byte arrays. */
export function toEvent(msg) {
  const event = { ...msg }
  if (typeof event.starter === 'string') {
    event.starterBytes = base64ToBytes(event.starter)
    delete event.starter
  }
  if (typeof event.model === 'string') {
    event.bytes = base64ToBytes(event.model)
    delete event.model
  }
  return event
}

export class CompetitionClient {
  constructor(opts) {
    this.signalingUrl = opts.signalingUrl
    this.roomId = String(opts.roomId || '').toUpperCase()
    this.role = opts.role === 'participant' ? 'participant' : 'spectator'
    this.hostKey = opts.hostKey || null
    this.captureThumb = opts.captureThumb || (() => null)
    this.onEvent = opts.onEvent || (() => {})
    this.WebSocketClass = opts.WebSocket || globalThis.WebSocket
    this.setTimeout = opts.setTimeout || ((fn, ms) => globalThis.setTimeout(fn, ms))
    this.clearTimeout = opts.clearTimeout || ((id) => globalThis.clearTimeout(id))
    this.setInterval = opts.setInterval || ((fn, ms) => globalThis.setInterval(fn, ms))
    this.clearInterval = opts.clearInterval || ((id) => globalThis.clearInterval(id))
    this.now = opts.now || (() => Date.now())
    this.random = opts.random || Math.random
    this.storage = opts.storage === undefined ? globalThis.localStorage : opts.storage
    this.crypto = opts.crypto || globalThis.crypto

    this.ws = null
    this.stopped = false
    this.backoff = RECONNECT_MIN_MS
    this.reconnectTimer = null
    this.pingTimer = null
    this.failedConnects = 0
    this.joinsOnSocket = 0
    this.welcomed = false

    // Participant state
    this.joined = false
    this.stopJoining = false
    this.ended = false
    this.latest = null // newest model base64 not yet sent
    this.lastSentModel = null
    this.lastModelAt = -Infinity
    this.modelTimer = null
    this.lastFrameType = null
    this.modelChangedSinceThumb = false
    this.lastThumbAt = -Infinity
    this.thumbTimer = null
    this.seq = 0 // last `seq` sent with a model or thumb (increasing on every socket)
    this.inflight = new Map() // seq → model base64 sent, waiting for `accepted` or an error
    this.lastAcceptedSeq = -1
    this.saved = true
    this.nameConfirmed = false
  }

  emit(event) {
    try {
      this.onEvent(event)
    } catch (err) {
      console.error('[competition] event handler failed', err)
    }
  }

  status(state) {
    this.emit({ type: 'status', state })
  }

  get token() {
    const key = tokenKey(this.roomId)
    let token = storageGet(this.storage, key)
    if (!token) {
      token = this.memoryToken || randomToken(this.crypto)
      this.memoryToken = token
      storageSet(this.storage, key, token)
    }
    return token
  }

  start() {
    this.stopped = false
    this.connect()
  }

  stop() {
    this.stopped = true
    this.clearTimers()
    if (this.ws) {
      try {
        this.ws.close(1000)
      } catch {
        // ignore
      }
      this.ws = null
    }
  }

  clearTimers() {
    for (const name of ['reconnectTimer', 'modelTimer', 'thumbTimer']) {
      if (this[name] !== null) this.clearTimeout(this[name])
      this[name] = null
    }
    if (this.pingTimer !== null) this.clearInterval(this.pingTimer)
    this.pingTimer = null
  }

  connect() {
    if (this.stopped) return
    this.status(this.ws === null && this.backoff === RECONNECT_MIN_MS ? 'connecting' : 'reconnecting')
    let ws
    try {
      ws = new this.WebSocketClass(competitionSocketUrl(this.signalingUrl, this.roomId))
    } catch {
      this.scheduleReconnect()
      return
    }
    this.ws = ws
    this.joined = false
    this.joinsOnSocket = 0
    this.welcomed = false
    ws.addEventListener('open', () => {
      if (this.ws !== ws) return
      this.status('open')
      if (this.pingTimer !== null) this.clearInterval(this.pingTimer)
      this.pingTimer = this.setInterval(() => this.sendRaw('ping'), PING_INTERVAL_MS)
    })
    ws.addEventListener('message', (e) => {
      if (this.ws !== ws || typeof e.data !== 'string' || e.data === 'pong') return
      let msg
      try {
        msg = JSON.parse(e.data)
      } catch {
        return
      }
      if (msg && typeof msg === 'object' && typeof msg.type === 'string') this.handle(msg)
    })
    ws.addEventListener('close', (e) => {
      if (this.ws !== ws) return
      this.ws = null
      this.joined = false
      // Models in flight on a closed socket are unknown; the reconnect sends the board again.
      this.inflight.clear()
      this.lastSentModel = null
      if (this.pingTimer !== null) this.clearInterval(this.pingTimer)
      this.pingTimer = null
      const final = FINAL_CLOSE_CODES.get(e?.code)
      if (final) {
        this.stopped = true
        this.clearTimers()
        this.status(final)
        return
      }
      if (!this.welcomed) this.failedConnects++
      if (e?.code === 4029 || this.failedConnects >= QUICK_FAILURES_BEFORE_SLOWDOWN) {
        // Rate limited (a 4029 close, or upgrades refused with HTTP 429 that
        // look like failed connections): wait at least 10 s plus jitter so a
        // misbehaving client never hammers the room.
        this.scheduleReconnect(
          Math.max(this.backoff, RATE_LIMIT_BACKOFF_MS) + Math.floor(this.random() * RATE_LIMIT_BACKOFF_MS)
        )
        return
      }
      this.scheduleReconnect()
    })
    ws.addEventListener('error', () => {
      // A close event follows.
    })
  }

  scheduleReconnect(delay) {
    if (this.stopped) return
    const wait = delay ?? this.backoff
    this.backoff = Math.min(RECONNECT_MAX_MS, Math.max(this.backoff * 2, wait))
    this.status('reconnecting')
    if (this.reconnectTimer !== null) this.clearTimeout(this.reconnectTimer)
    this.reconnectTimer = this.setTimeout(() => {
      this.reconnectTimer = null
      this.connect()
    }, wait)
  }

  sendRaw(text) {
    if (!this.ws || this.ws.readyState !== 1) return false
    try {
      this.ws.send(text)
      return true
    } catch {
      return false
    }
  }

  send(msg) {
    const ok = this.sendRaw(JSON.stringify(msg))
    if (ok) this.lastFrameType = msg.type
    return ok
  }

  handle(msg) {
    switch (msg.type) {
      case 'welcome':
        this.backoff = RECONNECT_MIN_MS
        this.failedConnects = 0
        this.welcomed = true
        this.emit(toEvent(msg))
        if (this.role === 'participant') {
          if (this.needsNamePrompt(msg)) {
            // First join of this competition on this device: ask for the name
            // (prefilled with the stored one) before taking a seat (plan §17 Q4).
            this.emit({ type: 'namePrompt', name: storageGet(this.storage, PLAYER_NAME_KEY) || '' })
          } else {
            this.sendJoin()
          }
        } else {
          this.send({ type: 'spectate' })
          if (this.hostKey) this.send({ type: 'host_auth', hostKey: this.hostKey })
        }
        return
      case 'accepted': {
        const model = this.takeInflight(msg)
        if (model !== undefined && !(msg.seq < this.lastAcceptedSeq)) {
          this.lastAccepted = model
          if (typeof msg.seq === 'number') this.lastAcceptedSeq = msg.seq
        }
        this.saved = this.inflight.size === 0 && this.latest === null
        this.emit({ ...toEvent(msg), saved: this.saved })
        // The first thumbnail follows the first accepted model; later ones
        // keep the 15 s spacing.
        if (this.modelChangedSinceThumb) this.scheduleThumb()
        return
      }
      case 'joined':
        this.joined = true
        this.nameConfirmed = true
        if (typeof msg.name === 'string' && msg.name) storageSet(this.storage, PLAYER_NAME_KEY, msg.name)
        this.emit(toEvent(msg))
        if (this.latest !== null) this.flushModel()
        return
      case 'error':
        this.handleError(msg)
        this.emit(toEvent(msg))
        return
      case 'settings':
        this.emit(toEvent(msg))
        // A model the server answered `not_started` goes out as soon as the
        // building starts (start_now), not only when its retry timer fires.
        if (this.joined && this.latest !== null) {
          if (this.modelTimer !== null) this.clearTimeout(this.modelTimer)
          this.modelTimer = null
          this.flushModel()
        }
        return
      default:
        this.emit(toEvent(msg))
    }
  }

  /**
   * The model a reply is about: by its echoed `seq`, or the oldest one in
   * flight when the server doesn't echo `seq` (older servers answer in order).
   */
  takeInflight(msg) {
    if (typeof msg.seq === 'number') {
      const b64 = this.inflight.get(msg.seq)
      this.inflight.delete(msg.seq)
      return b64
    }
    const first = this.inflight.entries().next()
    if (first.done) return undefined
    this.inflight.delete(first.value[0])
    return first.value[1]
  }

  /** Which kind of frame an error is about (`model`, `thumb` or null). */
  frameOf(msg) {
    if (msg.frame === 'model' || msg.frame === 'thumb') return msg.frame
    if (typeof msg.seq === 'number') return this.inflight.has(msg.seq) ? 'model' : 'thumb'
    return null
  }

  /** Keep a model the server didn't take yet (throttled, not started) and send it again after `wait`. */
  retryModel(msg, wait) {
    const b64 = this.takeInflight(msg)
    if (b64 === undefined) return
    if (this.latest === null) this.latest = b64
    if (this.lastSentModel === b64) this.lastSentModel = null
    if (this.modelTimer !== null) this.clearTimeout(this.modelTimer)
    this.modelTimer = this.setTimeout(() => {
      this.modelTimer = null
      this.flushModel()
    }, wait)
  }

  retryThumb(wait) {
    this.modelChangedSinceThumb = true
    this.scheduleThumb(wait)
  }

  handleError(msg) {
    const frame = this.frameOf(msg)
    switch (msg.code) {
      case 'full':
        this.stopJoining = true
        return
      case 'ended':
        if (frame === 'model') this.takeInflight(msg)
        if (this.joined) {
          this.ended = true
          this.latest = null
          if (this.modelTimer !== null) this.clearTimeout(this.modelTimer)
          if (this.thumbTimer !== null) this.clearTimeout(this.thumbTimer)
          this.modelTimer = null
          this.thumbTimer = null
        } else {
          this.stopJoining = true
        }
        return
      case 'kicked':
        storageRemove(this.storage, tokenKey(this.roomId))
        this.memoryToken = null
        this.stopped = true
        this.clearTimers()
        return
      case 'not_found':
      case 'full_spectators':
        this.stopped = true
        this.clearTimers()
        return
      case 'throttled': {
        const wait = Math.max(0, Number(msg.retryInMs) || MODEL_INTERVAL_MS)
        // Older servers don't say which frame; then it was the last one sent.
        if ((frame ?? this.lastFrameType) === 'thumb') this.retryThumb(wait)
        else this.retryModel(msg, wait)
        return
      }
      case 'not_started': {
        // Our clock said "building" a little before the server's did: keep
        // the frame and send it when the server's start has passed.
        const wait = Math.min(NOT_STARTED_MAX_RETRY_MS, Math.max(0, Number(msg.retryInMs) || 0)) + NOT_STARTED_MARGIN_MS
        if (frame === 'thumb') this.retryThumb(wait)
        else this.retryModel(msg, wait)
        return
      }
      case 'rejected_build':
        // The server answers with `resync`; the board goes back to the last
        // accepted build, so whatever was waiting is stale.
        this.takeInflight(msg)
        this.latest = null
        this.lastSentModel = null
        if (this.modelTimer !== null) this.clearTimeout(this.modelTimer)
        if (this.thumbTimer !== null) this.clearTimeout(this.thumbTimer)
        this.modelTimer = null
        this.thumbTimer = null
        this.modelChangedSinceThumb = false
        // The board goes back to the last accepted build.
        this.setSaved(this.inflight.size === 0)
        return
      default:
        // Any other error for a model (too_large, bad_request, …) resolves it
        // as not saved.
        if (frame === 'model') this.takeInflight(msg)
    }
  }

  needsNamePrompt(welcome) {
    if (this.nameConfirmed) return false
    if (storageGet(this.storage, tokenKey(this.roomId)) || this.memoryToken) return false
    // After the end nobody new can join: let the server say so without asking.
    const endAt = Number(welcome?.settings?.endAt)
    if (Number.isFinite(endAt) && Number(welcome.now) > endAt) return false
    return true
  }

  setSaved(saved) {
    if (this.saved === saved) return
    this.saved = saved
    this.emit({ type: 'saveState', saved })
  }

  sendJoin() {
    if (this.stopJoining) return
    const msg = { type: 'join', token: this.token }
    const name = storageGet(this.storage, PLAYER_NAME_KEY)
    if (name) msg.name = name
    if (this.send(msg)) this.joinsOnSocket++
  }

  /** The participant chose a name after `name_required`. */
  setName(name) {
    const clean = String(name || '').trim()
    if (!clean) return
    storageSet(this.storage, PLAYER_NAME_KEY, clean)
    this.nameConfirmed = true
    if (this.joined) return
    if (this.joinsOnSocket >= MAX_JOINS_PER_SOCKET && this.ws) {
      // Out of pre-join frames on this socket: the next `welcome` joins with
      // the stored name.
      const old = this.ws
      this.ws = null
      try {
        old.close(1000)
      } catch {
        // ignore
      }
      if (this.pingTimer !== null) this.clearInterval(this.pingTimer)
      this.pingTimer = null
      this.connect()
      return
    }
    this.sendJoin()
  }

  rename(name) {
    const clean = String(name || '').trim()
    if (!clean) return
    storageSet(this.storage, PLAYER_NAME_KEY, clean)
    if (this.joined) this.send({ type: 'rename', name: clean })
  }

  kick(seat) {
    this.send({ type: 'kick', seat })
  }

  startNow() {
    this.send({ type: 'start_now' })
  }

  endNow() {
    this.send({ type: 'end_now' })
  }

  /** Host: add building time (phase 2 F5; the server allows 1–10 minutes, up to 120 in all). */
  extend(minutes) {
    const m = Math.trunc(Number(minutes))
    if (!(m >= 1 && m <= EXTEND_MAX_MINUTES)) return false
    return this.send({ type: 'extend', minutes: m })
  }

  /**
   * Host: change the presentation stage (`stage_set`, phase 2 F0/F1). `patch`
   * may hold `view` ('grid' | 'spotlight'), `spotlightSeat` (a seat number to
   * pin, or null for auto-rotation) and `intervalMs` (8000 | 15000 | 30000).
   * A bad or empty patch is not sent.
   */
  stageSet(patch) {
    if (!patch || typeof patch !== 'object') return false
    const msg = { type: 'stage_set' }
    if (patch.view !== undefined) {
      if (!STAGE_VIEWS.includes(patch.view)) return false
      msg.view = patch.view
    }
    if (patch.spotlightSeat !== undefined) {
      const seat = patch.spotlightSeat
      if (seat !== null && !(Number.isInteger(seat) && seat >= 1)) return false
      msg.spotlightSeat = seat
    }
    if (patch.intervalMs !== undefined) {
      if (!SPOTLIGHT_INTERVALS.includes(patch.intervalMs)) return false
      msg.intervalMs = patch.intervalMs
    }
    if (Object.keys(msg).length === 1) return false
    return this.send(msg)
  }

  /** Host: show or hide the participants' names to everyone else (phase 2 F2). */
  setNamesShown(shown) {
    return this.send({ type: 'names_set', shown: Boolean(shown) })
  }

  /**
   * A participant's board changed. Sends at most one model per 3 s: the first
   * change at once, then the newest one when the interval is over. `final`
   * (time is up) goes out at once, with a thumbnail.
   */
  pushModel(bytes, { final = false } = {}) {
    if (this.ended || this.role !== 'participant') return
    const b64 = bytesToBase64(bytes || [])
    if (b64.length > MAX_MODEL_CHARS) return
    this.latest = b64
    if (b64 !== this.lastAccepted || this.inflight.size > 0) this.setSaved(false)
    if (final) {
      if (this.modelTimer !== null) this.clearTimeout(this.modelTimer)
      this.modelTimer = null
      this.flushModel()
      this.sendThumb()
      return
    }
    if (this.modelTimer !== null) return
    const wait = this.lastModelAt + MODEL_INTERVAL_MS - this.now()
    if (wait <= 0) {
      this.flushModel()
    } else {
      this.modelTimer = this.setTimeout(() => {
        this.modelTimer = null
        this.flushModel()
      }, wait)
    }
  }

  flushModel() {
    if (this.latest === null || !this.joined || this.ended) return
    const b64 = this.latest
    if (b64 === this.lastSentModel) {
      this.latest = null
      if (this.inflight.size === 0 && b64 === this.lastAccepted) this.setSaved(true)
      return
    }
    const seq = this.seq + 1
    if (!this.send({ type: 'model', seq, b: b64 })) return
    this.seq = seq
    this.latest = null
    this.lastSentModel = b64
    this.lastModelAt = this.now()
    this.inflight.set(seq, b64)
    this.modelChangedSinceThumb = true
  }

  scheduleThumb(retryIn) {
    if (this.thumbTimer !== null) {
      if (retryIn === undefined) return
      this.clearTimeout(this.thumbTimer)
    }
    const wait = retryIn ?? Math.max(0, this.lastThumbAt + THUMB_INTERVAL_MS - this.now())
    this.thumbTimer = this.setTimeout(() => {
      this.thumbTimer = null
      this.sendThumb()
    }, wait)
  }

  sendThumb() {
    if (!this.joined || !this.modelChangedSinceThumb) return
    let thumb = null
    try {
      thumb = this.captureThumb()
    } catch {
      thumb = null
    }
    const deliver = (t) => {
      if (typeof t !== 'string' || !/^data:image\/(webp|jpeg);base64,/.test(t) || t.length > MAX_THUMB_CHARS) return
      const seq = this.seq + 1
      if (this.send({ type: 'thumb', seq, t })) {
        this.seq = seq
        this.lastThumbAt = this.now()
        this.modelChangedSinceThumb = false
      }
    }
    if (thumb && typeof thumb.then === 'function') thumb.then(deliver, () => {})
    else deliver(thumb)
  }
}

/**
 * Create a competition on the server: random room id and host key, POST, a
 * fresh id on 409 (up to 3 retries). The host key is stored for the room so
 * the keyless host page `#/game/ROOM/host` authenticates as host on this
 * device (the spectator link `#/game/ROOM/watch` never does). Throws an Error whose `code` is
 * the server's error code (`rate_limited`, `quota_exceeded`,
 * `totp_required`, `totp_invalid`, `bad_starter`, …) or
 * `network` / `exists`.
 */
export async function createCompetition(signalingUrl, { settings, starterBytes, totp }, deps = {}) {
  const fetchFn = deps.fetch || globalThis.fetch
  const storage = deps.storage === undefined ? globalThis.localStorage : deps.storage
  const cryptoObj = deps.crypto || globalThis.crypto
  const now = deps.now || (() => Date.now())
  // The organizer's one-time verification code (§14); never stored.
  const code = typeof totp === 'string' && /^\d{6}$/.test(totp.trim()) ? totp.trim() : undefined
  const url = `${String(signalingUrl).replace(/\/+$/, '')}/competition/create`
  const starter = bytesToBase64(starterBytes || [])
  for (let attempt = 0; attempt < 4; attempt++) {
    const roomId = randomRoomId(cryptoObj)
    const hostKey = randomToken(cryptoObj)
    const body = {
      roomId,
      hostKey,
      settings: {
        maxParticipants: settings.maxParticipants,
        startAt: Math.max(Number(settings.startAt) || 0, now()),
        buildMinutes: settings.buildMinutes,
        // Names start hidden from everyone but the host (phase 2 F2); the
        // host shows them with `names_set`. The server defaults to shown for
        // stage-1 clients, so this is always sent.
        namesShown: settings.namesShown === true,
      },
      starter,
    }
    if (code) body.totp = code
    let res
    try {
      res = await fetchFn(url, {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify(body),
      })
    } catch {
      throw Object.assign(new Error('network'), { code: 'network' })
    }
    let data = {}
    try {
      data = await res.json()
    } catch {
      data = {}
    }
    if (res.status === 201 || (res.ok && data.ok)) {
      storageSet(storage, hostKeyKey(roomId), hostKey)
      return { ...data, roomId, hostKey }
    }
    if (res.status === 409) continue
    const errCode = typeof data.code === 'string' ? data.code : `http_${res.status}`
    throw Object.assign(new Error(errCode), { code: errCode })
  }
  throw Object.assign(new Error('exists'), { code: 'exists' })
}
