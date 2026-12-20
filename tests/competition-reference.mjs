// Reference decoder and kit validator for competition payloads, written straight
// from docs/plans/competition-mode.md §4.1–4.2. It is test-only: it cross-checks
// the shared fixtures (tests/fixtures/competition-payloads.json) independently of
// the Elm codec, the way the notes/signaling CompetitionRoom reads them.

export const MAX_PLACEMENTS = 3000
const MAX_COORD = 2 ** 24

class Malformed extends Error {
  constructor(reason = 'malformed') {
    super(reason)
    this.reason = reason
  }
}

function ensureDat(name) {
  const lower = name.toLowerCase()
  return lower.endsWith('.dat') || lower.endsWith('.ldr') || lower.endsWith('.mpd') ? name : `${name}.dat`
}

/** Decode uncompressed `BF` v1 bytes → Decoded, or `{ error }`. */
export function decodePayload(bytes) {
  let pos = 0
  let total = 0
  const need = (n) => {
    if (pos + n > bytes.length) throw new Malformed()
  }
  const u8 = () => {
    need(1)
    return bytes[pos++]
  }
  const u16 = () => {
    need(2)
    const v = bytes[pos] | (bytes[pos + 1] << 8)
    pos += 2
    return v
  }
  const i16 = () => {
    const v = u16()
    return v >= 0x8000 ? v - 0x10000 : v
  }
  const utf8 = (len) => {
    need(len)
    const s = new TextDecoder('utf-8', { fatal: true }).decode(Uint8Array.from(bytes.slice(pos, pos + len)))
    pos += len
    return s
  }
  const varint = () => {
    let value = 0
    for (let i = 0; i < 5; i++) {
      const b = u8()
      value += (b & 0x7f) * 2 ** (7 * i)
      if ((b & 0x80) === 0) return value % 2 === 0 ? value / 2 : -(value + 1) / 2
    }
    throw new Malformed()
  }
  try {
    if (u8() !== 0x42 || u8() !== 0x46 || u8() !== 0x01) throw new Malformed()
    const flags = u8()
    if (flags & 0xf0) throw new Malformed()
    const mode = flags & 1 ? 'puzzle' : 'free'
    const parts = []
    for (let n = u8(); n > 0; n--) parts.push(ensureDat(utf8(u8())))
    const colors = []
    for (let n = u8(); n > 0; n--) colors.push(u16())
    const placements = (count) => {
      total += count
      if (total > MAX_PLACEMENTS) throw new Malformed('too_many_parts')
      const list = []
      let x = 0
      let y = 0
      let z = 0
      for (let i = 0; i < count; i++) {
        const pi = u8()
        const ci = u8()
        if (pi >= parts.length || ci >= colors.length) throw new Malformed()
        const flag = u8()
        const rotMode = flag >> 6
        const rot = { mode: rotMode, base: flag & 0x1f }
        if (rotMode === 0 || rotMode === 1) {
          if (rot.base > 23) throw new Malformed()
          if (rotMode === 1) rot.yaw = u16()
        } else if (rotMode === 2) {
          rot.q = [i16(), i16(), i16()]
        } else {
          throw new Malformed()
        }
        x += varint()
        y += varint()
        z += varint()
        if (Math.abs(x) > MAX_COORD || Math.abs(y) > MAX_COORD || Math.abs(z) > MAX_COORD) throw new Malformed()
        list.push({ part: parts[pi], color: colors[ci], rot, x, y, z })
      }
      return list
    }
    const glued = flags & 4 ? placements(u16()) : []
    const loose = placements(u16())
    let kit = null
    if (mode === 'puzzle' && flags & 2) {
      kit = []
      for (let n = u8(); n > 0; n--) {
        const pi = u8()
        const ci = u8()
        if (pi >= parts.length || ci >= colors.length) throw new Malformed()
        kit.push({ part: parts[pi], color: colors[ci], count: u8() })
      }
    }
    const submodels = []
    if (flags & 8) {
      for (let n = u8(); n > 0; n--) {
        const name = utf8(u8())
        const g = placements(u16())
        const l = placements(u16())
        submodels.push({ name, glued: g, loose: l })
      }
    }
    if (pos !== bytes.length) throw new Malformed()
    return { mode, parts, colors, main: { glued, loose }, kit, submodels }
  } catch (err) {
    if (err instanceof Malformed) return { error: err.reason }
    if (err instanceof TypeError) return { error: 'malformed' }
    throw err
  }
}

export const kitKey = (part, color) => `${part.toLowerCase()}:${color}`

/** `LDraw.Parser.normaliseName`, which `Document.submodelByName` matches with. */
export function normaliseName(raw) {
  let v = raw.toLowerCase().replaceAll('\\', '/').trim()
  for (;;) {
    if (v.startsWith('./')) v = v.slice(2)
    else if (v.startsWith('/')) v = v.slice(1)
    else if (v.startsWith('ldraw/')) v = v.slice(6)
    else break
  }
  if (v.startsWith('parts/s/')) return 's/' + v.slice(8)
  if (v.startsWith('parts/')) return v.slice(6)
  if (v.startsWith('p/48/')) return '48/' + v.slice(5)
  if (v.startsWith('p/8/')) return '8/' + v.slice(4)
  if (v.startsWith('p/')) return v.slice(2)
  if (v.startsWith('models/')) return v.slice(7)
  return v
}

function referenceNames(decoded) {
  const names = new Set()
  for (const s of decoded.submodels) {
    names.add(normaliseName(s.name))
    names.add(normaliseName(ensureDat(s.name)))
  }
  return names
}

function isReference(decoded, placement) {
  return placement.part.trim() !== '' && referenceNames(decoded).has(normaliseName(placement.part))
}

function allLists(decoded) {
  return [decoded.main, ...decoded.submodels]
}

/** Server-counted bricks: every non-reference placement, main and submodels. */
export function bricksOf(decoded) {
  let n = 0
  for (const list of allLists(decoded)) {
    for (const p of [...list.glued, ...list.loose]) if (!isReference(decoded, p)) n++
  }
  return n
}

function countBy(list, key) {
  const counts = {}
  for (const item of list) counts[key(item)] = (counts[key(item)] || 0) + (item.count ?? 1)
  // A zero count offers nothing: treat it as absent.
  for (const k of Object.keys(counts)) if (counts[k] === 0) delete counts[k]
  return counts
}

function sameCounts(a, b) {
  const ka = Object.keys(a).sort()
  const kb = Object.keys(b).sort()
  return ka.length === kb.length && ka.every((k, i) => k === kb[i] && a[k] === b[k])
}

function sameGlued(a, b) {
  if (a.length !== b.length) return false
  const left = [...b]
  for (const p of a) {
    const i = left.findIndex(
      (q) =>
        kitKey(p.part, p.color) === kitKey(q.part, q.color) &&
        p.x === q.x &&
        p.y === q.y &&
        p.z === q.z &&
        p.rot.mode === q.rot.mode &&
        p.rot.base === q.rot.base &&
        (p.rot.mode !== 1 || Math.abs(p.rot.yaw - q.rot.yaw) <= 2) &&
        (p.rot.mode !== 2 || p.rot.q.every((c, j) => Math.abs(c - q.rot.q[j]) <= 2))
    )
    if (i < 0) return false
    left.splice(i, 1)
  }
  return true
}

/** Validate a build against a starter (§4.2) → `{ ok: true, bricks }` or `{ ok: false, reason, detail? }`. */
export function validateBuild(starter, build, kind) {
  if (build.error) return { ok: false, reason: build.error }
  const bricks = bricksOf(build)
  if (kind === 'free') return { ok: true, bricks }
  if (build.mode !== 'puzzle' || build.kit === null) return { ok: false, reason: 'mode_changed' }
  const key = (item) => kitKey(item.part, item.color)
  const kit = countBy(starter.kit, key)
  if (!sameCounts(kit, countBy(build.kit, key))) return { ok: false, reason: 'kit_changed' }
  // §4.2 order: mode → kit → submodel names → unglued references → glued base → loose counts.
  const names = (d) => d.submodels.map((x) => normaliseName(x.name))
  const sn = new Set(names(starter))
  const bn = names(build)
  if (new Set(bn).size !== bn.length || bn.length !== sn.size || bn.some((n) => !sn.has(n))) {
    return { ok: false, reason: 'submodels_changed' }
  }
  for (const list of allLists(build)) {
    if (list.loose.some((p) => isReference(build, p))) return { ok: false, reason: 'submodels_changed' }
  }
  if (!sameGlued(starter.main.glued, build.main.glued)) return { ok: false, reason: 'glued_changed' }
  for (const sub of starter.submodels) {
    const other = build.submodels.find((x) => normaliseName(x.name) === normaliseName(sub.name))
    if (!sameGlued(sub.glued, other.glued)) return { ok: false, reason: 'glued_changed' }
  }
  const used = {}
  for (const list of allLists(build)) {
    for (const p of list.loose) if (!isReference(build, p)) used[key(p)] = (used[key(p)] || 0) + 1
  }
  for (const [k, count] of Object.entries(used)) {
    const [part, color] = [k.slice(0, k.lastIndexOf(':')), Number(k.slice(k.lastIndexOf(':') + 1))]
    if (!(k in kit)) return { ok: false, reason: 'not_in_kit', detail: { part, color, allowed: 0, used: count } }
    if (count > kit[k]) return { ok: false, reason: 'kit_exceeded', detail: { part, color, allowed: kit[k], used: count } }
  }
  return { ok: true, bricks }
}

/** The fixture summary of a decoded payload (§4.3 `decoded`). */
export function summarize(decoded) {
  const looseCounts = (list) => countBy(list, (p) => kitKey(p.part, p.color))
  return {
    mode: decoded.mode,
    kit: decoded.kit,
    glued: decoded.main.glued,
    looseCounts: looseCounts(decoded.main.loose),
    submodels: decoded.submodels.map((s) => ({ name: s.name, glued: s.glued, looseCounts: looseCounts(s.loose) })),
    bricks: bricksOf(decoded),
  }
}

export function base64ToBytes(b64) {
  return Array.from(Buffer.from(b64, 'base64'))
}

function hasGluedYaw(decoded) {
  return allLists(decoded).some((list) => list.glued.some((p) => p.rot.mode === 1))
}

/**
 * Create-time starter rules (plan §3.1, CR-7) → `'ok'` or `'bad_starter'`: the
 * starter decodes; free mode is fine; a puzzle needs a kit block, a non-empty
 * kit without zero counts, no glued yaw placements, and must pass its own
 * validation.
 */
export function validateStarter(decoded) {
  if (decoded.error) return 'bad_starter'
  if (decoded.mode === 'free') return 'ok'
  if (decoded.kit === null || decoded.kit.length === 0 || decoded.kit.some((k) => k.count === 0)) return 'bad_starter'
  if (hasGluedYaw(decoded)) return 'bad_starter'
  return validateBuild(decoded, decoded, 'set').ok ? 'ok' : 'bad_starter'
}
