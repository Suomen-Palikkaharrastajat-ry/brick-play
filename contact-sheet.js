// Competition contact sheet (docs/plans/competition-phase2.md F4, E10): every
// seat's thumbnail with its name and seat number on one PNG, drawn on a canvas
// from what the spectator already holds. White background and large labels so
// it prints well and reads on a club's notice board or website.
//
// `contactSheetLayout` is pure (tests/contact-sheet.test.mjs); the drawing
// takes its canvas and image loader as dependencies.

export const SHEET_WIDTH = 1600
export const SHEET_MARGIN = 48
export const SHEET_GAP = 24
export const HEADER_HEIGHT = 132
export const FOOTER_HEIGHT = 56
export const LABEL_HEIGHT = 72
export const MAX_COLUMNS = 6
export const MAX_CARD_WIDTH = 640
// Thumbnails are the participant's canvas scaled to 256 px on the long side,
// so their aspect follows the device. The frame uses the typical (median)
// aspect of the sheet's thumbnails, 4:3 when there are none, within these bounds.
export const THUMB_ASPECT = 4 / 3
export const MIN_THUMB_ASPECT = 1
export const MAX_THUMB_ASPECT = 2

/** The thumbnail frame aspect for a sheet: the median of the images' aspects, clamped. */
export function sheetAspect(images) {
  const aspects = (Array.isArray(images) ? images : [])
    .filter((img) => img && img.width > 0 && img.height > 0)
    .map((img) => img.width / img.height)
    .sort((a, b) => a - b)
  if (aspects.length === 0) return THUMB_ASPECT
  const mid = Math.floor(aspects.length / 2)
  const median = aspects.length % 2 ? aspects[mid] : (aspects[mid - 1] + aspects[mid]) / 2
  return Math.min(MAX_THUMB_ASPECT, Math.max(MIN_THUMB_ASPECT, median))
}

/** Columns for `n` cards: a square-ish grid, at most 6 wide. */
export function contactSheetColumns(n) {
  const count = Math.max(1, Math.floor(Number(n) || 0))
  return Math.min(MAX_COLUMNS, Math.ceil(Math.sqrt(count)))
}

/**
 * Where everything goes on a sheet of `n` cards, `width` pixels wide: the
 * header, the footer and one cell per card (`thumb` box + `label` baseline
 * area). Cards are at most 640 px wide and centred; the height grows with
 * the rows.
 */
export function contactSheetLayout(n, width = SHEET_WIDTH, aspect = THUMB_ASPECT) {
  const count = Math.max(0, Math.floor(Number(n) || 0))
  const cols = contactSheetColumns(count)
  const rows = Math.max(1, Math.ceil(count / cols))
  const inner = width - 2 * SHEET_MARGIN
  const cardW = Math.max(1, Math.min(MAX_CARD_WIDTH, Math.floor((inner - (cols - 1) * SHEET_GAP) / cols)))
  const a = Number.isFinite(aspect) && aspect > 0 ? aspect : THUMB_ASPECT
  const thumbH = Math.round(cardW / a)
  const cardH = thumbH + LABEL_HEIGHT
  const gridW = cols * cardW + (cols - 1) * SHEET_GAP
  const left = Math.floor((width - gridW) / 2)
  const top = SHEET_MARGIN + HEADER_HEIGHT
  const cells = []
  for (let i = 0; i < count; i++) {
    const x = left + (i % cols) * (cardW + SHEET_GAP)
    const y = top + Math.floor(i / cols) * (cardH + SHEET_GAP)
    cells.push({
      x,
      y,
      w: cardW,
      h: cardH,
      thumb: { x, y, w: cardW, h: thumbH },
      label: { x: x + 12, y: y + thumbH + 12, w: cardW - 24, h: LABEL_HEIGHT - 16 },
    })
  }
  const gridH = rows * cardH + (rows - 1) * SHEET_GAP
  const height = top + gridH + SHEET_GAP + FOOTER_HEIGHT + SHEET_MARGIN
  return {
    width,
    height,
    cols,
    rows,
    header: { x: SHEET_MARGIN, y: SHEET_MARGIN, w: inner, h: HEADER_HEIGHT },
    footer: { x: SHEET_MARGIN, y: height - SHEET_MARGIN - FOOTER_HEIGHT, w: inner, h: FOOTER_HEIGHT },
    cells,
  }
}

/** Shorten `text` with an ellipsis until it fits `maxWidth` in the context's font. */
export function fitText(ctx, text, maxWidth) {
  const s = String(text ?? '')
  if (ctx.measureText(s).width <= maxWidth) return s
  let lo = 0
  let hi = s.length
  while (lo < hi) {
    const mid = Math.ceil((lo + hi) / 2)
    if (ctx.measureText(s.slice(0, mid) + '…').width <= maxWidth) lo = mid
    else hi = mid - 1
  }
  return s.slice(0, lo) + '…'
}

function loadImageDefault(src) {
  return new Promise((resolve) => {
    if (typeof src !== 'string' || !src.startsWith('data:image/')) {
      resolve(null)
      return
    }
    const img = new Image()
    img.onload = () => resolve(img)
    img.onerror = () => resolve(null)
    img.src = src
  })
}

/**
 * The colour of an image's top-left pixel (the participant's viewport
 * background), so letterbox bars blend into the thumbnail; null if unreadable.
 */
function sampleBackgroundDefault(img) {
  try {
    const c = document.createElement('canvas')
    c.width = 1
    c.height = 1
    const ctx = c.getContext('2d', { willReadFrequently: true })
    ctx.drawImage(img, 0, 0, 1, 1, 0, 0, 1, 1)
    const [r, g, b] = ctx.getImageData(0, 0, 1, 1).data
    return `rgb(${r}, ${g}, ${b})`
  } catch {
    return null
  }
}

function roundRect(ctx, x, y, w, h, r) {
  ctx.beginPath()
  ctx.moveTo(x + r, y)
  ctx.lineTo(x + w - r, y)
  ctx.quadraticCurveTo(x + w, y, x + w, y + r)
  ctx.lineTo(x + w, y + h - r)
  ctx.quadraticCurveTo(x + w, y + h, x + w - r, y + h)
  ctx.lineTo(x + r, y + h)
  ctx.quadraticCurveTo(x, y + h, x, y + h - r)
  ctx.lineTo(x, y + r)
  ctx.quadraticCurveTo(x, y, x + r, y)
  ctx.closePath()
}

const FONT = '"Outfit", system-ui, -apple-system, "Segoe UI", sans-serif'

/**
 * Draw a contact sheet: `{title, subtitle, date, footer, entries: [{label,
 * detail, thumb}]}`. `deps.createCanvas(w, h)` and `deps.loadImage(src)`
 * (resolving to an image or null) default to the DOM. Resolves to the canvas.
 */
export async function drawContactSheet(sheet, deps = {}) {
  const createCanvas =
    deps.createCanvas ||
    ((w, h) => {
      const c = document.createElement('canvas')
      c.width = w
      c.height = h
      return c
    })
  const loadImage = deps.loadImage || loadImageDefault
  const sampleBackground = deps.sampleBackground || sampleBackgroundDefault
  const entries = Array.isArray(sheet?.entries) ? sheet.entries : []
  const images = await Promise.all(entries.map((e) => Promise.resolve().then(() => loadImage(e?.thumb)).catch(() => null)))
  const layout = contactSheetLayout(entries.length, deps.width || SHEET_WIDTH, sheetAspect(images))
  const canvas = createCanvas(layout.width, layout.height)
  const ctx = canvas.getContext('2d')

  ctx.fillStyle = '#ffffff'
  ctx.fillRect(0, 0, layout.width, layout.height)

  // Header: title, subtitle and date, and a brand-coloured rule.
  const h = layout.header
  ctx.textBaseline = 'top'
  ctx.textAlign = 'left'
  ctx.fillStyle = '#05131d'
  ctx.font = `800 56px ${FONT}`
  ctx.fillText(fitText(ctx, sheet?.title || '', h.w), h.x, h.y)
  ctx.fillStyle = '#4b5563'
  ctx.font = `500 28px ${FONT}`
  const sub = [sheet?.subtitle, sheet?.date].filter((s) => typeof s === 'string' && s).join(' · ')
  ctx.fillText(fitText(ctx, sub, h.w), h.x, h.y + 70)
  ctx.fillStyle = '#facc15'
  ctx.fillRect(h.x, h.y + h.h - 14, h.w, 6)

  entries.forEach((entry, i) => {
    const cell = layout.cells[i]
    const t = cell.thumb
    ctx.save()
    roundRect(ctx, cell.x, cell.y, cell.w, cell.h, 12)
    ctx.fillStyle = '#f3f4f6'
    ctx.fill()
    ctx.clip()
    const img = images[i]
    if (img && img.width > 0 && img.height > 0) {
      const scale = Math.min(t.w / img.width, t.h / img.height)
      const w = img.width * scale
      const hh = img.height * scale
      // Letterbox bars (a thumbnail of another aspect) in the image's own background.
      let bg = null
      try {
        bg = sampleBackground(img)
      } catch {
        bg = null
      }
      ctx.fillStyle = typeof bg === 'string' && bg ? bg : '#e5e7eb'
      ctx.fillRect(t.x, t.y, t.w, t.h)
      ctx.drawImage(img, t.x + (t.w - w) / 2, t.y + (t.h - hh) / 2, w, hh)
    } else {
      // No thumbnail yet: a calm placeholder with the detail line (seat, bricks).
      ctx.fillStyle = '#e5e7eb'
      ctx.fillRect(t.x, t.y, t.w, t.h)
      ctx.fillStyle = '#9ca3af'
      ctx.textAlign = 'center'
      ctx.textBaseline = 'middle'
      ctx.font = `600 ${Math.max(14, Math.round(t.w / 14))}px ${FONT}`
      ctx.fillText(fitText(ctx, entry?.detail || '', t.w - 24), t.x + t.w / 2, t.y + t.h / 2)
      ctx.textAlign = 'left'
      ctx.textBaseline = 'top'
    }
    ctx.restore()
    ctx.strokeStyle = '#d1d5db'
    ctx.lineWidth = 2
    roundRect(ctx, cell.x, cell.y, cell.w, cell.h, 12)
    ctx.stroke()

    const l = cell.label
    ctx.fillStyle = '#05131d'
    ctx.font = `700 ${Math.min(30, Math.max(16, Math.round(cell.w / 11)))}px ${FONT}`
    ctx.fillText(fitText(ctx, entry?.label || '', l.w), l.x, l.y)
    ctx.fillStyle = '#4b5563'
    ctx.font = `500 ${Math.min(22, Math.max(13, Math.round(cell.w / 15)))}px ${FONT}`
    ctx.fillText(fitText(ctx, entry?.detail || '', l.w), l.x, l.y + l.h / 2 + 4)
  })

  if (sheet?.footer) {
    const f = layout.footer
    ctx.fillStyle = '#6b7280'
    ctx.font = `500 20px ${FONT}`
    ctx.textAlign = 'right'
    ctx.textBaseline = 'bottom'
    ctx.fillText(fitText(ctx, sheet.footer, f.w), f.x + f.w, f.y + f.h)
  }
  return canvas
}

/** A canvas as a PNG blob. */
export function canvasToPng(canvas) {
  return new Promise((resolve, reject) => {
    canvas.toBlob((blob) => (blob ? resolve(blob) : reject(new Error('toBlob failed'))), 'image/png')
  })
}
