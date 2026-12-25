import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import {
  createPlayClubBridge,
  isEmbeddedInClub,
  resolveInitialPlayerName,
} from './club-integration.js'

describe('brick-play club-integration', () => {
  it('detects club embedding from ?embed=club or allowed referrer', () => {
    const parent = { postMessage: () => {} }
    assert.equal(
      isEmbeddedInClub(
        { parent, location: { search: '?embed=club', hostname: 'rakenna.palikkaharrastajat.fi' } },
        { referrer: '' },
      ),
      true,
    )
    assert.equal(
      isEmbeddedInClub(
        { parent, location: { search: '', hostname: 'rakenna.palikkaharrastajat.fi' } },
        { referrer: 'https://kerhotila.palikkaharrastajat.fi/' },
      ),
      true,
    )
    const standalone = { location: { search: '?embed=club', hostname: 'rakenna.palikkaharrastajat.fi' } }
    standalone.parent = standalone
    assert.equal(isEmbeddedInClub(standalone, { referrer: '' }), false)
  })

  it('prefers Kerhotila visitor name when embedded or no local name is stored', () => {
    const parent = { postMessage: () => {} }
    const win = {
      parent,
      location: { search: '?embed=club&name=Kalle&lang=fi', hostname: 'rakenna.palikkaharrastajat.fi' },
    }
    assert.equal(resolveInitialPlayerName({ storedName: 'OldName', win, doc: { referrer: '' } }), 'Kalle')

    const standalone = { location: { search: '?name=Kalle', hostname: 'rakenna.palikkaharrastajat.fi' } }
    standalone.parent = standalone
    assert.equal(resolveInitialPlayerName({ storedName: 'OldName', win: standalone, doc: { referrer: '' } }), 'OldName')
    assert.equal(resolveInitialPlayerName({ storedName: '', win: standalone, doc: { referrer: '' } }), 'Kalle')
  })

  it('posts carry-build and live competition/watch sessions to parent Brick Club', () => {
    const sent = []
    const names = []
    let msgListener = null
    const win = {
      parent: { postMessage: (msg, origin) => sent.push({ msg, origin }) },
      location: {
        hostname: 'rakenna.palikkaharrastajat.fi',
        search: '?embed=club&name=Veera&lang=fi',
        hash: '#b/BUILD99',
      },
      addEventListener: (_t, fn) => {
        msgListener = fn
      },
      removeEventListener: () => {
        msgListener = null
      },
    }
    const doc = { referrer: 'https://kerhotila.palikkaharrastajat.fi/' }

    const bridge = createPlayClubBridge({
      win,
      doc,
      language: 'fi',
      onVisitorName: (name) => names.push(name),
    })

    assert.equal(bridge.embedded, true)
    assert.deepEqual(names, ['Veera'])

    assert.equal(bridge.carryBuild(), true)
    assert.equal(
      bridge.reportSession({ active: true, kind: 'competition', code: 'KISA42', hash: '#/game/KISA42' }),
      true,
    )
    assert.equal(bridge.reportSession({ active: false }), true)

    msgListener({
      origin: 'https://kerhotila.palikkaharrastajat.fi',
      data: { type: 'brick-club:visitor-context', name: 'Veera 2', lang: 'fi', isMember: true },
    })
    assert.deepEqual(names, ['Veera', 'Veera 2'])

    assert.deepEqual(
      sent.map((entry) => entry.msg),
      [
        {
          type: 'brick-club:carry-build',
          game: 'play',
          hash: '#b/BUILD99',
          title: 'Rakennelma',
        },
        {
          type: 'brick-club:session-state',
          game: 'play',
          active: true,
          kind: 'competition',
          code: 'KISA42',
          hash: '#/game/KISA42',
        },
        {
          type: 'brick-club:session-state',
          game: 'play',
          active: false,
          kind: '',
          code: '',
          hash: '',
        },
      ],
    )

    bridge.destroy()
  })
})
