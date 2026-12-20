import test from 'node:test'
import assert from 'node:assert/strict'
import {
  CompetitionClient,
  competitionRoute,
  createCompetition,
  bytesToBase64,
  base64ToBytes,
  competitionSocketUrl,
  randomToken,
  randomRoomId,
  tokenKey,
  hostKeyKey,
  PLAYER_NAME_KEY,
  toEvent,
  encodeThumbnail,
} from '../competition.js'

// ── Fakes ─────────────────────────────────────────────────────────────────────

function fakeClock() {
  let now = 1_000_000
  let nextId = 1
  const timers = new Map()
  const clock = {
    now: () => now,
    setTimeout: (fn, ms) => {
      const id = nextId++
      timers.set(id, { at: now + Math.max(0, ms), fn, every: null })
      return id
    },
    clearTimeout: (id) => timers.delete(id),
    setInterval: (fn, ms) => {
      const id = nextId++
      timers.set(id, { at: now + ms, fn, every: ms })
      return id
    },
    clearInterval: (id) => timers.delete(id),
    advance(ms) {
      const target = now + ms
      for (;;) {
        let due = null
        for (const [id, t] of timers) if (t.at <= target && (!due || t.at < due[1].at)) due = [id, t]
        if (!due) break
        const [id, t] = due
        now = t.at
        if (t.every) t.at += t.every
        else timers.delete(id)
        t.fn()
      }
      now = target
    },
    pending: () => timers.size,
    nextDelay: () => Math.min(...[...timers.values()].map((t) => t.at - now)),
  }
  return clock
}

function fakeStorage(initial = {}) {
  const map = new Map(Object.entries(initial))
  return {
    getItem: (k) => (map.has(k) ? map.get(k) : null),
    setItem: (k, v) => map.set(k, String(v)),
    removeItem: (k) => map.delete(k),
    map,
  }
}

const fakeCrypto = () => {
  let seed = 7
  return {
    getRandomValues(arr) {
      for (let i = 0; i < arr.length; i++) arr[i] = (seed = (seed * 1103515245 + 12345) & 0x7fffffff) & 0xff
      return arr
    },
  }
}

function fakeSockets() {
  const sockets = []
  class FakeWebSocket {
    constructor(url) {
      this.url = url
      this.readyState = 0
      this.sent = []
      this.listeners = {}
      sockets.push(this)
    }
    addEventListener(type, fn) {
      ;(this.listeners[type] ||= []).push(fn)
    }
    send(data) {
      this.sent.push(data)
    }
    close(code = 1000) {
      this.readyState = 3
      this.closeCode = code
    }
    // test helpers
    open() {
      this.readyState = 1
      for (const fn of this.listeners.open || []) fn({})
    }
    receive(msg) {
      for (const fn of this.listeners.message || []) fn({ data: typeof msg === 'string' ? msg : JSON.stringify(msg) })
    }
    serverClose(code) {
      this.readyState = 3
      for (const fn of this.listeners.close || []) fn({ code })
    }
    json() {
      return this.sent.filter((s) => s !== 'ping').map((s) => JSON.parse(s))
    }
    types() {
      return this.json().map((m) => m.type)
    }
  }
  return { FakeWebSocket, sockets }
}

const welcome = (extra = {}) => ({
  type: 'welcome',
  roomId: 'K7P2X4Q',
  now: 1_000_000,
  kind: 'set',
  settings: { maxParticipants: 2, startAt: 0, endAt: 9_000_000, buildMinutes: 15 },
  seatsTaken: 0,
  starter: bytesToBase64([0x42, 0x46, 1, 0]),
  ...extra,
})

const knownDevice = () => fakeStorage({ [tokenKey('K7P2X4Q')]: 'S'.repeat(32) })

function setup({ role = 'participant', storage = knownDevice(), hostKey, thumb = 'data:image/webp;base64,AAAA' } = {}) {
  const clock = fakeClock()
  const { FakeWebSocket, sockets } = fakeSockets()
  const events = []
  const client = new CompetitionClient({
    signalingUrl: 'https://signal.example',
    roomId: 'k7p2x4q',
    role,
    hostKey,
    captureThumb: () => thumb,
    onEvent: (e) => events.push(e),
    WebSocket: FakeWebSocket,
    setTimeout: clock.setTimeout,
    clearTimeout: clock.clearTimeout,
    setInterval: clock.setInterval,
    clearInterval: clock.clearInterval,
    now: clock.now,
    random: () => 0.5,
    storage,
    crypto: fakeCrypto(),
  })
  client.start()
  const ws = () => sockets[sockets.length - 1]
  return { client, clock, sockets, ws, events, storage }
}

function seated(opts) {
  const s = setup(opts)
  s.ws().open()
  s.ws().receive(welcome())
  s.ws().receive({ type: 'joined', seat: 1, name: 'Aino', resumed: false, now: 1_000_000, settings: welcome().settings, bricks: 0 })
  s.ws().sent.length = 0
  return s
}

// ── Helpers ───────────────────────────────────────────────────────────────────

test('base64 round-trips bytes and matches Buffer', () => {
  for (const bytes of [[], [0], [1, 2], [1, 2, 3], [255, 254, 253, 0, 7], Array.from({ length: 300 }, (_, i) => (i * 37) & 255)]) {
    const b64 = bytesToBase64(bytes)
    assert.equal(b64, Buffer.from(bytes).toString('base64'))
    assert.deepEqual(base64ToBytes(b64), bytes)
  }
  assert.deepEqual(base64ToBytes('not base64!'), [])
})

test('tokens are 32-char base64url, room ids 7 chars of the room alphabet', () => {
  const token = randomToken(fakeCrypto())
  assert.match(token, /^[A-Za-z0-9_-]{32}$/)
  assert.match(randomRoomId(fakeCrypto()), /^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{7}$/)
})

test('socket URL uses ws(s) and the competition path', () => {
  assert.equal(competitionSocketUrl('https://a.example/', 'ROOM1'), 'wss://a.example/competition/ROOM1')
  assert.equal(competitionSocketUrl('http://localhost:8787', 'ROOM1'), 'ws://localhost:8787/competition/ROOM1')
})

test('starter and model base64 become byte arrays in events', () => {
  assert.deepEqual(toEvent({ type: 'welcome', starter: 'QkYBAA==' }), { type: 'welcome', starterBytes: [0x42, 0x46, 1, 0] })
  assert.deepEqual(toEvent({ type: 'seat', seat: 2, model: 'AQI=' }), { type: 'seat', seat: 2, bytes: [1, 2] })
  assert.deepEqual(toEvent({ type: 'resync', model: 'AQI=' }), { type: 'resync', bytes: [1, 2] })
})

// ── Participant ───────────────────────────────────────────────────────────────

test('participant joins on welcome with its stored token and name', () => {
  const storage = fakeStorage({ [tokenKey('K7P2X4Q')]: 'T'.repeat(32), [PLAYER_NAME_KEY]: 'Aino' })
  const { ws, events } = setup({ storage })
  assert.equal(ws().url, 'wss://signal.example/competition/K7P2X4Q')
  ws().open()
  ws().receive(welcome())
  assert.deepEqual(ws().json(), [{ type: 'join', token: 'T'.repeat(32), name: 'Aino' }])
  const w = events.find((e) => e.type === 'welcome')
  assert.deepEqual(w.starterBytes, [0x42, 0x46, 1, 0])
  assert.equal(w.starter, undefined)
})

test('first join of a competition asks for the name, prefilled; the token is then reused without asking', () => {
  const storage = fakeStorage({ [PLAYER_NAME_KEY]: 'Aino' })
  const { ws, client, clock, events } = setup({ storage })
  ws().open()
  ws().receive(welcome())
  assert.deepEqual(ws().json(), [])
  assert.deepEqual(events.at(-1), { type: 'namePrompt', name: 'Aino' })
  client.setName('Aino K')
  const token = ws().json()[0].token
  assert.deepEqual(ws().json(), [{ type: 'join', token, name: 'Aino K' }])
  assert.equal(storage.getItem(tokenKey('K7P2X4Q')), token)
  ws().serverClose(1006)
  clock.advance(1000)
  ws().open()
  ws().receive(welcome())
  assert.deepEqual(ws().json(), [{ type: 'join', token, name: 'Aino K' }])
})

test('a device that already has a seat token for the room joins without asking', () => {
  const { ws, events } = setup()
  ws().open()
  ws().receive(welcome())
  assert.deepEqual(ws().types(), ['join'])
  assert.equal(events.some((e) => e.type === 'namePrompt'), false)
})

test('after the end a new device does not get the name prompt', () => {
  const { ws, events } = setup({ storage: fakeStorage() })
  ws().open()
  ws().receive(welcome({ now: 9_000_001 }))
  assert.deepEqual(ws().types(), ['join'])
  assert.equal(events.some((e) => e.type === 'namePrompt'), false)
})

test('name_required waits for setName, then stores the name and re-joins', () => {
  const { ws, client, storage, events } = setup()
  ws().open()
  ws().receive(welcome())
  assert.equal(ws().json()[0].name, undefined)
  ws().receive({ type: 'error', code: 'name_required' })
  assert.equal(events.at(-1).code, 'name_required')
  client.setName('  Veeti ')
  assert.equal(storage.getItem(PLAYER_NAME_KEY), 'Veeti')
  assert.deepEqual(ws().json()[1], { type: 'join', token: ws().json()[0].token, name: 'Veeti' })
})

test('joined stores the server name and its model becomes bytes', () => {
  const { ws, storage, events } = setup()
  ws().open()
  ws().receive(welcome())
  ws().receive({ type: 'joined', seat: 3, name: 'Server Name', resumed: true, now: 1, settings: {}, bricks: 2, model: 'AQI=' })
  assert.equal(storage.getItem(PLAYER_NAME_KEY), 'Server Name')
  assert.deepEqual(events.at(-1).bytes, [1, 2])
})

test('after full, reconnects do not join again', () => {
  const { ws, clock } = setup()
  ws().open()
  ws().receive(welcome())
  ws().receive({ type: 'error', code: 'full' })
  ws().serverClose(1006)
  clock.advance(1000)
  ws().open()
  ws().receive(welcome())
  assert.deepEqual(ws().json(), [])
})

test('kicked clears the token and never reconnects', () => {
  const { ws, clock, storage, sockets } = seated()
  assert.ok(storage.getItem(tokenKey('K7P2X4Q')))
  ws().receive({ type: 'error', code: 'kicked' })
  ws().serverClose(4003)
  clock.advance(60000)
  assert.equal(storage.getItem(tokenKey('K7P2X4Q')), null)
  assert.equal(sockets.length, 1)
})

test('a replaced socket (4001) does not fight back', () => {
  const { ws, clock, sockets, events } = seated()
  ws().serverClose(4001)
  clock.advance(60000)
  assert.equal(sockets.length, 1)
  assert.deepEqual(events.at(-1), { type: 'status', state: 'replaced' })
})

test('reconnect backoff: 1 s, 2 s, then at least 10 s with jitter after repeated failed connects', () => {
  const { ws, clock, sockets } = setup()
  const delays = []
  for (let i = 0; i < 6; i++) {
    ws().serverClose(1006)
    delays.push(clock.nextDelay())
    clock.advance(clock.nextDelay())
  }
  assert.deepEqual(delays.slice(0, 2), [1000, 2000])
  for (const d of delays.slice(2)) assert.ok(d >= 10000 && d <= 25000, `delay ${d}`)
  assert.equal(sockets.length, 7)
})

test('a welcome resets the backoff; drops after a good session retry quickly', () => {
  const { ws, clock } = setup()
  for (let i = 0; i < 4; i++) {
    ws().serverClose(1006)
    clock.advance(clock.nextDelay())
  }
  ws().open()
  ws().receive(welcome())
  ws().serverClose(1006)
  assert.equal(clock.nextDelay(), 1000)
})

test('the name flow never sends more than two joins on one socket', () => {
  const { ws, client, sockets } = setup()
  ws().open()
  ws().receive(welcome())
  ws().receive({ type: 'error', code: 'name_required' })
  client.setName('A')
  ws().receive({ type: 'error', code: 'name_required' })
  client.setName('Aino')
  assert.equal(sockets[0].types().filter((t) => t === 'join').length, 2)
  assert.equal(sockets.length, 2)
  ws().open()
  ws().receive(welcome())
  assert.deepEqual(ws().json(), [{ type: 'join', token: sockets[0].json()[0].token, name: 'Aino' }])
})

test('rate limited close (4029) backs off at least 10 s with jitter', () => {
  const { ws, clock, sockets } = setup()
  ws().open()
  ws().serverClose(4029)
  const delay = clock.nextDelay()
  assert.ok(delay >= 10000 && delay <= 20000, `delay ${delay}`)
  clock.advance(9999)
  assert.equal(sockets.length, 1)
  clock.advance(delay)
  assert.equal(sockets.length, 2)
})

test('pings every 25 s while open', () => {
  const { ws, clock } = setup()
  ws().open()
  clock.advance(50000)
  assert.deepEqual(
    ws().sent.filter((s) => s === 'ping'),
    ['ping', 'ping']
  )
})

test('a burst of pushes sends the first at once and the newest 3 s later', () => {
  const { ws, client, clock } = seated()
  for (let i = 0; i < 10; i++) {
    client.pushModel([0x42, 0x46, 1, i])
    clock.advance(100)
  }
  let models = ws().json().filter((m) => m.type === 'model')
  assert.deepEqual(
    models.map((m) => m.b),
    [bytesToBase64([0x42, 0x46, 1, 0])]
  )
  clock.advance(2000)
  models = ws().json().filter((m) => m.type === 'model')
  assert.deepEqual(
    models.map((m) => m.b),
    [bytesToBase64([0x42, 0x46, 1, 0]), bytesToBase64([0x42, 0x46, 1, 9])]
  )
})

test('pushes before joining are held until joined', () => {
  const { ws, client } = setup()
  ws().open()
  ws().receive(welcome())
  client.pushModel([1, 2, 3])
  assert.deepEqual(ws().types(), ['join'])
  ws().receive({ type: 'joined', seat: 1, name: 'A', resumed: false, now: 1, settings: {}, bricks: 0 })
  assert.deepEqual(ws().types(), ['join', 'model'])
})

test('final bypasses the interval and sends a thumbnail', () => {
  const { ws, client, clock } = seated()
  client.pushModel([1])
  clock.advance(500)
  client.pushModel([2], { final: true })
  assert.deepEqual(ws().types(), ['model', 'model', 'thumb'])
})

test('throttled resends the newest model after retryInMs', () => {
  const { ws, client, clock } = seated()
  client.pushModel([1])
  ws().receive({ type: 'error', code: 'throttled', retryInMs: 1200 })
  clock.advance(1199)
  assert.equal(ws().json().filter((m) => m.type === 'model').length, 1)
  clock.advance(1)
  assert.deepEqual(
    ws().json().filter((m) => m.type === 'model').map((m) => m.b),
    [bytesToBase64([1]), bytesToBase64([1])]
  )
})

test('rejected_build drops the pending model', () => {
  const { ws, client, clock } = seated()
  client.pushModel([1])
  client.pushModel([2])
  ws().receive({ type: 'error', code: 'rejected_build', reason: 'kit_exceeded' })
  clock.advance(10000)
  assert.deepEqual(
    ws().json().filter((m) => m.type === 'model').map((m) => m.b),
    [bytesToBase64([1])]
  )
})

test('nothing is sent after ended', () => {
  const { ws, client, clock } = seated()
  ws().receive({ type: 'error', code: 'ended' })
  client.pushModel([1])
  client.pushModel([2], { final: true })
  clock.advance(20000)
  assert.deepEqual(ws().types(), [])
})

const accepted = (ws) => ws().receive({ type: 'accepted', modelAt: 1, bricks: 3 })

test('thumbnails follow accepted models, at most every 15 s', () => {
  const { ws, client, clock } = seated()
  client.pushModel([1])
  clock.advance(5000)
  assert.deepEqual(ws().types(), ['model'])
  accepted(ws)
  clock.advance(0)
  assert.deepEqual(ws().types(), ['model', 'thumb'])
  // camera moves send nothing: no push, no thumbnail
  clock.advance(30000)
  client.pushModel([2])
  accepted(ws)
  clock.advance(0)
  assert.deepEqual(ws().types(), ['model', 'thumb', 'model', 'thumb'])
  client.pushModel([3])
  clock.advance(3000)
  accepted(ws)
  clock.advance(11999)
  assert.deepEqual(ws().types(), ['model', 'thumb', 'model', 'thumb', 'model'])
  clock.advance(1)
  assert.equal(ws().types().filter((t) => t === 'thumb').length, 3)
})

test('a rejected model never gets a thumbnail', () => {
  const { ws, client, clock } = seated()
  client.pushModel([1])
  ws().receive({ type: 'error', code: 'rejected_build', reason: 'kit_exceeded' })
  clock.advance(60000)
  assert.deepEqual(ws().types(), ['model'])
})

test('saved state: unsaved on a change, saved when every sent model is accepted', () => {
  const { ws, client, clock, events } = seated()
  const states = () => events.filter((e) => e.type === 'saveState' || e.type === 'accepted').map((e) => e.saved)
  client.pushModel([1])
  client.pushModel([2])
  accepted(ws)
  assert.deepEqual(states(), [false, false])
  clock.advance(3000)
  accepted(ws)
  assert.deepEqual(states(), [false, false, true])
  assert.equal(events.at(-1).bricks, 3)
  // an unchanged board is still saved
  client.pushModel([2])
  clock.advance(3000)
  assert.deepEqual(states(), [false, false, true])
})

test('the final model counts as saved only once accepted', () => {
  const { ws, client, events } = seated()
  client.pushModel([1], { final: true })
  assert.equal(events.at(-1).saved, false)
  accepted(ws)
  assert.equal(events.at(-1).saved, true)
})

// ── Acknowledgement by sequence number ────────────────────────────────────────

const sent = (ws, type) => ws().json().filter((m) => m.type === type)
const saveStates = (events) => events.filter((e) => e.type === 'saveState' || e.type === 'accepted').map((e) => e.saved)

test('models and thumbnails carry an increasing seq', () => {
  const { ws, client, clock } = seated()
  client.pushModel([1])
  ws().receive({ type: 'accepted', seq: 1, modelAt: 1, bricks: 1 })
  clock.advance(3000)
  client.pushModel([2])
  assert.deepEqual(
    ws().json().map((m) => [m.type, m.seq]),
    [
      ['model', 1],
      ['thumb', 2],
      ['model', 3],
    ]
  )
})

test('accepted is matched by seq, whatever the order', () => {
  const { ws, client, clock, events } = seated()
  client.pushModel([1])
  clock.advance(3000)
  client.pushModel([2])
  ws().receive({ type: 'accepted', seq: 2, modelAt: 2, bricks: 2 })
  assert.equal(events.at(-1).saved, false, 'seq 1 is still open')
  ws().receive({ type: 'accepted', seq: 1, modelAt: 1, bricks: 1 })
  assert.equal(events.at(-1).saved, true)
  // The newest accepted model (seq 2) is the saved one: pushing it again stays saved.
  client.pushModel([2])
  clock.advance(3000)
  assert.equal(sent(ws, 'model').length, 2)
  assert.deepEqual(saveStates(events).slice(-1), [true])
  // An accepted for a seq this client never sent changes nothing.
  ws().receive({ type: 'accepted', seq: 99, modelAt: 3, bricks: 9 })
  client.pushModel([1])
  assert.equal(events.at(-1).saved, false)
})

test('not_started keeps the model pending and sends it again after retryInMs (never stuck saving)', () => {
  const { ws, client, clock, events } = seated()
  client.pushModel([1])
  ws().receive({ type: 'error', code: 'not_started', seq: 1, frame: 'model', retryInMs: 1500 })
  assert.equal(client.saved, false)
  clock.advance(1599)
  assert.equal(sent(ws, 'model').length, 1)
  clock.advance(1)
  assert.deepEqual(
    sent(ws, 'model').map((m) => [m.seq, m.b]),
    [
      [1, bytesToBase64([1])],
      [2, bytesToBase64([1])],
    ]
  )
  ws().receive({ type: 'accepted', seq: 2, modelAt: 5, bricks: 1 })
  assert.equal(events.at(-1).saved, true)
  assert.equal(client.saved, true)
})

test('not_started: a newer board replaces the pending model', () => {
  const { ws, client, clock } = seated()
  client.pushModel([1])
  client.pushModel([2])
  ws().receive({ type: 'error', code: 'not_started', seq: 1, frame: 'model', retryInMs: 500 })
  clock.advance(600)
  assert.deepEqual(
    sent(ws, 'model').map((m) => m.b),
    [bytesToBase64([1]), bytesToBase64([2])]
  )
})

test('not_started: the start transition (settings) sends the pending model at once', () => {
  const { ws, client } = seated()
  client.pushModel([1])
  ws().receive({ type: 'error', code: 'not_started', seq: 1, frame: 'model', retryInMs: 60000 })
  ws().receive({ type: 'settings', now: 2_000_000, settings: { ...welcome().settings, startAt: 2_000_000 } })
  assert.deepEqual(
    sent(ws, 'model').map((m) => m.seq),
    [1, 2]
  )
})

test('not_started for a thumbnail sends it again after retryInMs', () => {
  const { ws, client, clock } = seated()
  client.pushModel([1])
  ws().receive({ type: 'accepted', seq: 1, modelAt: 1, bricks: 1 })
  clock.advance(0)
  ws().receive({ type: 'error', code: 'not_started', seq: 2, frame: 'thumb', retryInMs: 400 })
  clock.advance(499)
  assert.equal(sent(ws, 'thumb').length, 1)
  clock.advance(1)
  assert.equal(sent(ws, 'thumb').length, 2)
  assert.equal(sent(ws, 'model').length, 1, 'the accepted model is not resent')
})

test('throttled names its frame: a throttled thumbnail leaves a model in flight alone', () => {
  const { ws, client, clock, events } = seated()
  client.pushModel([1])
  ws().receive({ type: 'accepted', seq: 1, modelAt: 1, bricks: 1 })
  clock.advance(3000)
  client.pushModel([2]) // seq 3, sent after thumb seq 2
  ws().receive({ type: 'error', code: 'throttled', seq: 2, frame: 'thumb', retryInMs: 5000 })
  clock.advance(10000)
  assert.equal(sent(ws, 'model').length, 2, 'the model is not resent')
  ws().receive({ type: 'accepted', seq: 3, modelAt: 2, bricks: 2 })
  assert.equal(events.at(-1).saved, true)
  assert.equal(sent(ws, 'thumb').length, 2, 'the thumbnail is retried')
})

test('throttled names its frame: a throttled model is resent even if a thumbnail went out last', () => {
  const { ws, client, clock } = seated()
  client.pushModel([1])
  ws().receive({ type: 'accepted', seq: 1, modelAt: 1, bricks: 1 })
  clock.advance(15000) // thumb seq 2
  client.pushModel([2]) // model seq 3
  client.sendThumb() // thumb seq 4 is now the last frame sent
  assert.deepEqual([ws().json().at(-1).type, ws().json().at(-1).seq], ['thumb', 4])
  ws().receive({ type: 'error', code: 'throttled', seq: 3, frame: 'model', retryInMs: 800 })
  clock.advance(800)
  assert.deepEqual(
    sent(ws, 'model').map((m) => m.b),
    [bytesToBase64([1]), bytesToBase64([2]), bytesToBase64([2])]
  )
})

test('a rejected seq resolves only that model; the others still count', () => {
  const { ws, client, clock, events } = seated()
  client.pushModel([1])
  clock.advance(3000)
  client.pushModel([2])
  ws().receive({ type: 'error', code: 'rejected_build', seq: 1, frame: 'model', reason: 'kit_exceeded' })
  assert.equal(client.saved, false)
  ws().receive({ type: 'accepted', seq: 2, modelAt: 2, bricks: 2 })
  assert.equal(events.at(-1).saved, true)
})

test('other errors for a model (too_large) resolve it as not saved', () => {
  const { ws, client } = seated()
  client.pushModel([1])
  ws().receive({ type: 'error', code: 'too_large', seq: 1, frame: 'model' })
  assert.equal(client.inflight.size, 0)
  assert.equal(client.saved, false)
})

test('oversized thumbnails are skipped', () => {
  const { ws, client, clock } = seated({ thumb: 'data:image/webp;base64,' + 'A'.repeat(60001) })
  client.pushModel([1])
  clock.advance(2000)
  assert.deepEqual(ws().types(), ['model'])
})

// ── Spectator / host ──────────────────────────────────────────────────────────

test('spectator spectates on welcome and authenticates as host with a key', () => {
  const { ws, client } = setup({ role: 'spectator', hostKey: 'H'.repeat(32) })
  ws().open()
  ws().receive(welcome())
  client.kick(3)
  client.startNow()
  client.endNow()
  assert.deepEqual(ws().json(), [
    { type: 'spectate' },
    { type: 'host_auth', hostKey: 'H'.repeat(32) },
    { type: 'kick', seat: 3 },
    { type: 'start_now' },
    { type: 'end_now' },
  ])
})

test('host extend sends {type: extend, minutes}; out-of-range minutes are not sent', () => {
  const { ws, client } = setup({ role: 'spectator', hostKey: 'H'.repeat(32) })
  ws().open()
  ws().receive(welcome())
  ws().sent.length = 0
  assert.equal(client.extend(5), true)
  assert.equal(client.extend(0), false)
  assert.equal(client.extend(11), false)
  assert.equal(client.extend('x'), false)
  client.extend(10)
  assert.deepEqual(ws().json(), [
    { type: 'extend', minutes: 5 },
    { type: 'extend', minutes: 10 },
  ])
})

test('settings after extend and the limit_reached error reach Elm verbatim', () => {
  const { ws, events } = setup({ role: 'spectator', hostKey: 'H'.repeat(32) })
  ws().open()
  ws().receive(welcome())
  const settings = { maxParticipants: 2, startAt: 0, endAt: 9_300_000, buildMinutes: 20 }
  ws().receive({ type: 'settings', now: 1_000_500, settings })
  ws().receive({ type: 'error', code: 'limit_reached', message: 'max 120 minutes' })
  assert.deepEqual(events.at(-2), { type: 'settings', now: 1_000_500, settings })
  assert.equal(events.at(-1).type, 'error')
  assert.equal(events.at(-1).code, 'limit_reached')
})

test('host stageSet sends stage_set with only valid fields; bad or empty patches are not sent', () => {
  const { ws, client } = setup({ role: 'spectator', hostKey: 'H'.repeat(32) })
  ws().open()
  ws().receive(welcome())
  ws().sent.length = 0
  assert.equal(client.stageSet({ view: 'spotlight' }), true)
  assert.equal(client.stageSet({ spotlightSeat: 3 }), true)
  assert.equal(client.stageSet({ spotlightSeat: null, intervalMs: 8000 }), true)
  assert.equal(client.stageSet({ view: 'grid', spotlightSeat: 2, intervalMs: 30000 }), true)
  for (const bad of [
    {},
    null,
    { view: 'vote' },
    { view: 'reveal' },
    { spotlightSeat: 0 },
    { spotlightSeat: 1.5 },
    { spotlightSeat: '1' },
    { intervalMs: 10000 },
    { intervalMs: '8000' },
    { view: 'spotlight', intervalMs: 1 },
  ]) {
    assert.equal(client.stageSet(bad), false, JSON.stringify(bad))
  }
  assert.deepEqual(ws().json(), [
    { type: 'stage_set', view: 'spotlight' },
    { type: 'stage_set', spotlightSeat: 3 },
    { type: 'stage_set', spotlightSeat: null, intervalMs: 8000 },
    { type: 'stage_set', view: 'grid', spotlightSeat: 2, intervalMs: 30000 },
  ])
})

test('host setNamesShown sends names_set with a boolean', () => {
  const { ws, client } = setup({ role: 'spectator', hostKey: 'H'.repeat(32) })
  ws().open()
  ws().receive(welcome())
  ws().sent.length = 0
  assert.equal(client.setNamesShown(true), true)
  client.setNamesShown(false)
  client.setNamesShown(0)
  assert.deepEqual(ws().json(), [
    { type: 'names_set', shown: true },
    { type: 'names_set', shown: false },
    { type: 'names_set', shown: false },
  ])
})

test('stage, names and anonymous seat frames reach Elm verbatim', () => {
  const { ws, events } = setup({ role: 'spectator' })
  ws().open()
  const stage = { v: 2, view: 'spotlight', spotlight: { seat: null, since: 1_000_000, intervalMs: 8000 } }
  ws().receive({ ...welcome(), stage })
  assert.deepEqual(events.at(-1).stage, stage)
  ws().receive({ type: 'stage', ...stage, v: 3 })
  assert.deepEqual(events.at(-1), { type: 'stage', ...stage, v: 3 })
  ws().receive({ type: 'names', shown: false, names: [] })
  assert.deepEqual(events.at(-1), { type: 'names', shown: false, names: [] })
  ws().receive({ type: 'seat', seat: 1, anon: 7, online: true, bricks: 2, model: 'AQI=' })
  assert.equal(events.at(-1).anon, 7)
  assert.equal('name' in events.at(-1), false)
  assert.deepEqual(events.at(-1).bytes, [1, 2])
})

test('spectator without a key only spectates; seats arrive with bytes', () => {
  const { ws, events, client } = setup({ role: 'spectator' })
  ws().open()
  ws().receive(welcome())
  ws().receive({ type: 'seat', seat: 1, name: 'A', online: true, bricks: 2, model: 'AQI=', thumb: 'data:image/webp;base64,AA' })
  client.pushModel([1])
  assert.deepEqual(ws().types(), ['spectate'])
  assert.deepEqual(events.at(-1).bytes, [1, 2])
  assert.equal(events.at(-1).thumb, 'data:image/webp;base64,AA')
})

// ── createCompetition ─────────────────────────────────────────────────────────

function fakeFetch(responses) {
  const calls = []
  const fetch = async (url, init) => {
    calls.push({ url, body: JSON.parse(init.body) })
    const [status, data] = responses.shift()
    return { status, ok: status >= 200 && status < 300, json: async () => data }
  }
  return { fetch, calls }
}

const createArgs = { settings: { maxParticipants: 20, startAt: 5, buildMinutes: 15 }, starterBytes: [0x42, 0x46, 1, 0] }

test('createCompetition retries 409 with a fresh id and stores the host key', async () => {
  const storage = fakeStorage()
  const { fetch, calls } = fakeFetch([
    [409, { code: 'exists' }],
    [201, { ok: true, kind: 'free', settings: {}, now: 1 }],
  ])
  const result = await createCompetition('https://signal.example/', createArgs, { fetch, storage, crypto: fakeCrypto(), now: () => 1000 })
  assert.equal(calls.length, 2)
  assert.equal(calls[0].url, 'https://signal.example/competition/create')
  assert.notEqual(calls[0].body.roomId, calls[1].body.roomId)
  assert.equal(result.roomId, calls[1].body.roomId)
  assert.equal(storage.getItem(hostKeyKey(result.roomId)), calls[1].body.hostKey)
  assert.match(calls[1].body.hostKey, /^[A-Za-z0-9_-]{32}$/)
  assert.equal(calls[1].body.starter, 'QkYBAA==')
  assert.deepEqual(calls[1].body.settings, { maxParticipants: 20, startAt: 1000, buildMinutes: 15, namesShown: false })
  assert.equal(calls[1].body.totp, undefined)
})

test('createCompetition gives up after 3 retries', async () => {
  const { fetch, calls } = fakeFetch([[409, {}], [409, {}], [409, {}], [409, {}]])
  await assert.rejects(createCompetition('https://s', createArgs, { fetch, storage: fakeStorage(), crypto: fakeCrypto() }), { code: 'exists' })
  assert.equal(calls.length, 4)
})

test('createCompetition sends a 6-digit totp, never stores it, and maps error codes', async () => {
  const storage = fakeStorage()
  for (const code of ['totp_required', 'totp_invalid', 'rate_limited', 'quota_exceeded']) {
    const status = code.startsWith('totp') ? 403 : 429
    const { fetch, calls } = fakeFetch([[status, { error: 'x', code }]])
    await assert.rejects(createCompetition('https://s', { ...createArgs, totp: ' 123456 ' }, { fetch, storage, crypto: fakeCrypto() }), { code })
    assert.equal(calls[0].body.totp, '123456')
  }
  const { fetch, calls } = fakeFetch([[500, {}]])
  await assert.rejects(createCompetition('https://s', { ...createArgs, totp: '12ab' }, { fetch, storage, crypto: fakeCrypto() }), { code: 'http_500' })
  assert.equal(calls[0].body.totp, undefined)
  assert.equal([...storage.map.values()].some((v) => v.includes('123456')), false)
})

test('createCompetition reports network failures', async () => {
  const fetch = async () => {
    throw new Error('offline')
  }
  await assert.rejects(createCompetition('https://s', createArgs, { fetch, storage: fakeStorage(), crypto: fakeCrypto() }), { code: 'network' })
})

// ── Thumbnails ────────────────────────────────────────────────────────────────

test('thumbnails are WebP where the browser can encode it', () => {
  const canvas = { toDataURL: (type, q) => `data:${type};base64,` + 'A'.repeat(q === 0.5 ? 70000 : 100) }
  assert.equal(encodeThumbnail(canvas), 'data:image/webp;base64,' + 'A'.repeat(100))
})

test('a browser that returns PNG for WebP (Safari) falls back to JPEG', () => {
  const calls = []
  const canvas = {
    toDataURL: (type, q) => {
      calls.push([type, q])
      return type === 'image/jpeg' ? `data:image/jpeg;base64,${q}` : 'data:image/png;base64,AAAA'
    },
  }
  assert.equal(encodeThumbnail(canvas), 'data:image/jpeg;base64,0.6')
  assert.deepEqual(calls, [
    ['image/webp', 0.5],
    ['image/webp', 0.35],
    ['image/jpeg', 0.6],
  ])
})

test('a thumbnail too large in every format is skipped', () => {
  const canvas = { toDataURL: (type) => `data:${type};base64,` + 'A'.repeat(60001) }
  assert.equal(encodeThumbnail(canvas), null)
})

// ── Routes (S2-3: the spectator link is never the host) ──────────────────────

const KEY = 'abcdefghijklmnopqrstuvwxyz_-0123'

test('competitionRoute: participant and spectator links never carry a host key', () => {
  const storage = fakeStorage({ [hostKeyKey('K7P2X4Q')]: KEY })
  assert.deepEqual(competitionRoute('#/game/k7p2x4q/b/QkYBAA', storage), {
    roomId: 'K7P2X4Q',
    role: 'participant',
    hostKey: null,
    rewriteHash: null,
  })
  // Even in the browser that created the competition (key stored), /watch is a spectator.
  for (const hash of ['#/game/K7P2X4Q/watch', `#/game/K7P2X4Q/watch/${KEY}`]) {
    assert.deepEqual(competitionRoute(hash, storage), {
      roomId: 'K7P2X4Q',
      role: 'spectator',
      hostKey: null,
      rewriteHash: null,
    })
  }
  assert.equal(competitionRoute('#/grid/K7P2X4Q', storage), null)
  assert.equal(competitionRoute('#/game/ABC', storage), null)
})

test('competitionRoute: the host link stores the key and drops it from the address', () => {
  const storage = fakeStorage()
  assert.deepEqual(competitionRoute(`#/game/K7P2X4Q/host/${KEY}`, storage), {
    roomId: 'K7P2X4Q',
    role: 'host',
    hostKey: KEY,
    rewriteHash: '#/game/K7P2X4Q/host',
  })
  assert.equal(storage.getItem(hostKeyKey('K7P2X4Q')), KEY)
  // The rewritten address keeps working from the stored key.
  assert.deepEqual(competitionRoute('#/game/K7P2X4Q/host', storage), {
    roomId: 'K7P2X4Q',
    role: 'host',
    hostKey: KEY,
    rewriteHash: null,
  })
})

test('competitionRoute: #/game/ROOM/host without a stored key is hostMissing', () => {
  for (const storage of [fakeStorage(), null]) {
    assert.deepEqual(competitionRoute('#/game/K7P2X4Q/host', storage), {
      roomId: 'K7P2X4Q',
      role: 'hostMissing',
      hostKey: null,
      rewriteHash: null,
    })
  }
  // A malformed key is not a key.
  assert.equal(competitionRoute('#/game/K7P2X4Q/host/short', fakeStorage()).role, 'hostMissing')
})

test('competitionRoute: a host link still works for this page when storage throws', () => {
  const throwing = {
    getItem() {
      throw new Error('denied')
    },
    setItem() {
      throw new Error('denied')
    },
  }
  const route = competitionRoute(`#/game/K7P2X4Q/host/${KEY}`, throwing)
  assert.equal(route.role, 'host')
  assert.equal(route.hostKey, KEY)
  assert.equal(route.rewriteHash, '#/game/K7P2X4Q/host')
})
