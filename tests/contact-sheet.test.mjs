import test from 'node:test'
import assert from 'node:assert/strict'
import {
  contactSheetLayout,
  contactSheetColumns,
  drawContactSheet,
  fitText,
  MAX_CARD_WIDTH,
  SHEET_WIDTH,
  sheetAspect,
  THUMB_ASPECT,
} from '../contact-sheet.js'

const overlaps = (a, b) => a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h

for (const n of [1, 2, 5, 12, 50]) {
  test(`contactSheetLayout: ${n} cards fit 1600 px wide without overlap`, () => {
    const layout = contactSheetLayout(n)
    assert.equal(layout.width, SHEET_WIDTH)
    assert.equal(layout.cells.length, n)
    for (const c of layout.cells) {
      assert.ok(c.x >= 0 && c.x + c.w <= layout.width, `x ${c.x}+${c.w}`)
      assert.ok(c.y >= layout.header.y + layout.header.h, 'below the header')
      assert.ok(c.y + c.h <= layout.footer.y, 'above the footer')
      assert.ok(c.w <= MAX_CARD_WIDTH)
      // the thumbnail and the label are inside the card, one above the other
      assert.ok(c.thumb.y + c.thumb.h <= c.label.y)
      assert.ok(c.label.y + c.label.h <= c.y + c.h)
    }
    for (let i = 0; i < n; i++) for (let j = i + 1; j < n; j++) assert.ok(!overlaps(layout.cells[i], layout.cells[j]), `${i} vs ${j}`)
    assert.ok(layout.footer.y + layout.footer.h <= layout.height)
  })
}

test('contactSheetLayout: square-ish columns, at most 6; one card is centred', () => {
  assert.deepEqual([1, 2, 4, 5, 9, 12, 30, 50].map(contactSheetColumns), [1, 2, 2, 3, 3, 4, 6, 6])
  const one = contactSheetLayout(1)
  const c = one.cells[0]
  assert.equal(c.w, MAX_CARD_WIDTH)
  assert.ok(Math.abs(c.x + c.w / 2 - SHEET_WIDTH / 2) <= 1)
  assert.equal(contactSheetLayout(50).rows, 9)
})

test('contactSheetLayout: no cards is still a valid sheet', () => {
  const layout = contactSheetLayout(0)
  assert.equal(layout.cells.length, 0)
  assert.ok(layout.height > 0)
})

function fakeCtx() {
  const calls = []
  const ctx = new Proxy(
    { calls },
    {
      get(target, prop) {
        if (prop in target) return target[prop]
        if (prop === 'measureText') return (s) => ({ width: String(s).length * 10 })
        return (...args) => calls.push([prop, ...args])
      },
      set(target, prop, value) {
        calls.push([`set:${String(prop)}`, value])
        return true
      },
    }
  )
  return ctx
}

test('fitText shortens with an ellipsis', () => {
  const ctx = fakeCtx()
  assert.equal(fitText(ctx, 'Aino', 100), 'Aino')
  assert.equal(fitText(ctx, 'abcdefghij', 50), 'abcd…')
})

test('drawContactSheet draws every thumbnail, label and a placeholder for a missing one', async () => {
  const ctx = fakeCtx()
  let size = null
  const canvas = await drawContactSheet(
    {
      title: 'Palikkakisa K7P2X4Q',
      subtitle: '2 rakennelmaa',
      date: '20.12.2026',
      footer: 'rakenna.example',
      entries: [
        { label: 'Aino', detail: '#1 · 3 palikkaa', thumb: 'data:image/webp;base64,AA' },
        { label: 'Eetu', detail: '#2 · 0 palikkaa', thumb: '' },
      ],
    },
    {
      createCanvas: (w, h) => {
        size = [w, h]
        return { getContext: () => ctx }
      },
      loadImage: async (src) => (src ? { width: 256, height: 192, src } : null),
    }
  )
  assert.ok(canvas)
  assert.deepEqual(size, [SHEET_WIDTH, contactSheetLayout(2).height])
  const texts = ctx.calls.filter((c) => c[0] === 'fillText').map((c) => c[1])
  assert.deepEqual(texts, [
    'Palikkakisa K7P2X4Q',
    '2 rakennelmaa · 20.12.2026',
    'Aino',
    '#1 · 3 palikkaa',
    '#2 · 0 palikkaa', // the placeholder
    'Eetu',
    '#2 · 0 palikkaa',
    'rakenna.example',
  ])
  const images = ctx.calls.filter((c) => c[0] === 'drawImage')
  assert.equal(images.length, 1)
  assert.equal(images[0][1].src, 'data:image/webp;base64,AA')
})

test('drawContactSheet survives an image loader that throws', async () => {
  const ctx = fakeCtx()
  await drawContactSheet(
    { title: 'T', entries: [{ label: 'A', detail: 'd', thumb: 'data:image/webp;base64,AA' }] },
    {
      createCanvas: () => ({ getContext: () => ctx }),
      loadImage: () => {
        throw new Error('boom')
      },
    }
  )
  assert.equal(ctx.calls.filter((c) => c[0] === 'drawImage').length, 0)
})

test('sheetAspect: the median thumbnail aspect, clamped; 4:3 without images', () => {
  assert.equal(sheetAspect([]), THUMB_ASPECT)
  assert.equal(sheetAspect([null, { width: 0, height: 0 }]), THUMB_ASPECT)
  assert.equal(sheetAspect([{ width: 256, height: 160 }]), 1.6)
  assert.equal(sheetAspect([{ width: 256, height: 160 }, { width: 256, height: 160 }, { width: 144, height: 256 }]), 1.6)
  assert.equal(sheetAspect([{ width: 144, height: 256 }]), 1) // portrait phones: square frame
  assert.equal(sheetAspect([{ width: 256, height: 64 }]), 2)
})

test('contactSheetLayout: the thumbnail frame follows the given aspect', () => {
  const c = contactSheetLayout(1, SHEET_WIDTH, 1.6).cells[0]
  assert.equal(c.thumb.h, Math.round(c.thumb.w / 1.6))
  assert.equal(contactSheetLayout(1).cells[0].thumb.h, Math.round(MAX_CARD_WIDTH / THUMB_ASPECT))
})

test('drawContactSheet: the frame matches the thumbnails and bars use the image background', async () => {
  const ctx = fakeCtx()
  await drawContactSheet(
    {
      title: 'T',
      entries: [
        { label: 'A', detail: 'a', thumb: 'data:image/webp;base64,AA' },
        { label: 'B', detail: 'b', thumb: 'data:image/webp;base64,BB' },
        { label: 'C', detail: 'c', thumb: 'data:image/webp;base64,CC' },
      ],
    },
    {
      createCanvas: () => ({ getContext: () => ctx }),
      loadImage: async (src) => (src.endsWith('BB') ? { width: 144, height: 256, src } : { width: 256, height: 160, src }),
      sampleBackground: () => 'rgb(8, 19, 28)',
    }
  )
  const layout = contactSheetLayout(3, SHEET_WIDTH, 1.6)
  const draws = ctx.calls.filter((c) => c[0] === 'drawImage')
  // Two of three are 16:10: the frame is 16:10 and they fill it exactly (no bars).
  const t0 = layout.cells[0].thumb
  assert.deepEqual(draws[0].slice(2), [t0.x, t0.y, t0.w, t0.h])
  assert.ok(ctx.calls.some((c) => c[0] === 'set:fillStyle' && c[1] === 'rgb(8, 19, 28)'))
})
