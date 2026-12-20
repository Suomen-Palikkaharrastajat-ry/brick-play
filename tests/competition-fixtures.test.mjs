// Cross-checks the shared competition fixtures (tests/fixtures/competition-payloads.json)
// with the reference decoder/validator written from the plan (§4.1–4.2). The Elm side
// (tests/CompetitionPayloadTest.elm) checks the same bytes against Studio.HashPayload.
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { decodePayload, summarize, validateBuild, validateStarter, base64ToBytes } from './competition-reference.mjs'
import { generate } from '../scripts/gen-competition-fixtures.mjs'

const fixtureUrl = new URL('./fixtures/competition-payloads.json', import.meta.url)
const fixtures = JSON.parse(readFileSync(fixtureUrl, 'utf8'))
const byName = Object.fromEntries(fixtures.payloads.map((p) => [p.name, p]))
const decodedOf = (name) => decodePayload(base64ToBytes(byName[name].b64))

test('fixture names are unique and every case names known payloads', () => {
  assert.equal(Object.keys(byName).length, fixtures.payloads.length)
  for (const c of fixtures.cases) {
    assert.ok(byName[c.starter], `${c.name}: starter ${c.starter}`)
    assert.ok(byName[c.build], `${c.name}: build ${c.build}`)
    assert.ok(['free', 'set'].includes(c.kind), c.name)
  }
})

test('every payload is standard padded base64 within the 40000-char model limit', () => {
  for (const p of fixtures.payloads) {
    assert.match(p.b64, /^[A-Za-z0-9+/]*={0,2}$/, p.name)
    assert.equal(p.b64.length % 4, 0, p.name)
    assert.ok(p.b64.length <= 40000, p.name)
  }
})

test('every payload decodes to its summary, or to its error', () => {
  for (const p of fixtures.payloads) {
    const decoded = decodedOf(p.name)
    if (p.error) {
      assert.equal(decoded.error, p.error, p.name)
      assert.equal(p.decoded, null, p.name)
    } else {
      assert.equal(decoded.error, undefined, p.name)
      assert.deepEqual(summarize(decoded), p.decoded, p.name)
    }
  }
})

test('every case validates as expected', () => {
  for (const c of fixtures.cases) {
    const result = validateBuild(decodedOf(c.starter), decodedOf(c.build), c.kind)
    assert.equal(result.ok ? 'ok' : result.reason, c.expect, c.name)
  }
})

test('an accepted build reports the server-counted bricks', () => {
  const result = validateBuild(decodedOf('set-base'), decodedOf('set-within-kit'), 'set')
  assert.deepEqual(result, { ok: true, bricks: byName['set-within-kit'].decoded.bricks })
  assert.equal(result.bricks, 5)
})

test('kit rejections carry part/colour detail', () => {
  const result = validateBuild(decodedOf('set-base'), decodedOf('set-one-too-many'), 'set')
  assert.deepEqual(result.detail, { part: '3001.dat', color: 4, allowed: 2, used: 3 })
})

test('glued quaternions survive the Elm decode → re-encode round trip within ±2 (§11)', () => {
  const before = byName['rot-quaternion-glued'].decoded.glued
  const after = byName['rot-quaternion-reencoded'].decoded.glued
  assert.equal(before.length, after.length)
  before.forEach((p, i) => {
    assert.equal(after[i].rot.mode, 2)
    p.rot.q.forEach((c, j) => assert.ok(Math.abs(c - after[i].rot.q[j]) <= 2, `${i}/${j}`))
  })
})

test('glued yaw placements come back as quaternions after an Elm round trip (§11 finding)', () => {
  const before = byName['rot-yaw-glued'].decoded.glued
  const after = byName['rot-yaw-reencoded'].decoded.glued
  assert.deepEqual(
    before.map((p) => p.rot.mode),
    [1, 1]
  )
  assert.deepEqual(
    after.map((p) => p.rot.mode),
    [2, 2]
  )
  assert.deepEqual(
    after.map((p) => [p.x, p.y, p.z]),
    before.map((p) => [p.x, p.y, p.z])
  )
})

test('tests/CompetitionFixtures.elm is generated from the JSON', () => {
  const elm = readFileSync(new URL('./CompetitionFixtures.elm', import.meta.url), 'utf8')
  assert.equal(elm, generate(fixtures))
})

test('every create-time starter case is judged as expected', () => {
  assert.ok(fixtures.starters.length > 0)
  for (const s of fixtures.starters) {
    assert.ok(byName[s.payload], s.name)
    assert.equal(validateStarter(decodedOf(s.payload)), s.expect, s.name)
  }
})

test('submodel names are UTF-8 and match references by LDraw name', () => {
  const decoded = decodedOf('submodel-non-ascii')
  assert.deepEqual(
    decoded.submodels.map((s) => s.name),
    ['Talo ä.ldr']
  )
  assert.equal(byName['submodel-non-ascii'].decoded.bricks, 1)
})

test('a prepared grouped starter carries no loose submodel reference', () => {
  const board = decodedOf('set-grouped-partial-board')
  const prepared = decodedOf('set-grouped-partial-starter')
  assert.equal(board.submodels.length, 1)
  assert.equal(prepared.submodels.length, 0)
  assert.equal(validateBuild(board, board, 'set').reason, 'submodels_changed')
  assert.deepEqual(validateBuild(prepared, prepared, 'set'), { ok: true, bricks: 4 })
})
