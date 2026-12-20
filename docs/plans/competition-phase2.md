# Plan: Competition mode phase 2 — stage, spotlight, reveal, voting, export, +5 min

Status: plan only. It builds on `competition-mode.md` rev. 2 (§3 protocol, §8 cost, §17 decisions) and on the
in-flight change from `competition-mode-code-review.md`: `seq` echo on `accepted`, `error not_started`, and
`frame` on `throttled`. Branches: brick-play `claude/share-game`, notes `claude/competition-room`.
"§n" without a file refers to this document; "P1 §n" refers to `competition-mode.md`.

## 0. Features and size (pick a subset)

| # | Feature | notes/signaling | brick-play | Total | Depends on |
|---|---------|-----------------|------------|-------|------------|
| F0 | **Stage**: host-driven presentation state, phone remote | S | M | **M** | — |
| F5 | **Host "+5 min"** (`extend`) | S | S | **S** | — |
| F1 | **Spotlight**: rotating 3D build on the projector | — (uses F0) | M | **M** | F0 |
| F4 | **Export**: all builds as `.mpd` + contact sheet PNG | — | M | **M** | — |
| F2 | **Reveal**: hidden names, step-by-step reveal | M | M | **M** | F0 |
| F3 | **Voting**: phone ballots, categories, podium | L | L | **L** | F0 (F2 recommended) |

Cheapest useful subset: F5 + F4 (no protocol change for F4). F1 needs F0. F3 is the largest part and is much
better together with F2, because anonymous voting avoids popularity votes.

## 1. Decisions

| # | Decision | Rationale |
|---|----------|-----------|
| E1 | **One `stage` object in the DO, driven by the host and broadcast to every socket.** The projector opens the *spectator* link in presentation mode and follows the stage. The host steers from the host link on a phone. | One mechanism serves spotlight, reveal, voting and results. The projector never needs the host key (P1 rev. 2: keep the host link off the screen). |
| E2 | **Spotlight rotation is computed by the clients, not ticked by the server.** The stage stores `{seat|null, since, intervalMs}`. With `seat = null` the featured seat is `eligible[floor((serverNow − since)/intervalMs) mod n]`. Eligible seats are the non-kicked seats with a model, ordered by display number (`anon`, §E4). | No server timers, alarms or writes per rotation. All projectors agree, because they share the server clock offset. |
| E3 | Stage changes are **persisted coalesced**: a `stageDirty` flag rides the existing 10 s flush timer, and is also flushed on host close, `end_now` and alarm. | A host tapping "next" 50 times costs ≤ 1 row write per 10 s, not 50. Losing ≤ 10 s of stage on eviction is harmless. |
| E4 | **Display numbers**: every seat gets a random `anon` number (1..maxParticipants, unique, fixed at seat creation). Hidden names show as "Rakennelma 7" / "Build 7". | Seat numbers reveal join order (the child who sat down first). A random number doesn't. |
| E5 | **Anonymity is enforced server-side** (`settings.anonymous`, chosen at create, default **on**, Q2). Until a seat is revealed, `name` is **omitted** from every frame to non-host spectators, voters and other participants. The host always gets names (needed to kick). The client also hides names in presentation mode on the host's own device. | Children's names never reach a projected or shared screen while hidden, and votes are about builds, not friends. It can't be turned on later: names already sent can't be recalled. It can be turned off (reveal all) at any time. |
| E6 | **Reveal** = view `reveal` + `cursor` into a server-computed `order`, plus a separate `reveal_name` command that releases names. Moving the cursor back never "un-reveals". Order: `results` (least votes first, winner last) when results exist, else by `anon`. | Name release is the only privacy-relevant step, so it is an explicit, auditable command. A drum-roll order comes for free from the vote results. |
| E7 | **Voting** opens only after building ends (`phase ended`). Audience `participants` (default) or `everyone`. One ballot per voter key: `p:<seat>` for participants (seat token, robust), `v:<sha256(voterToken)>` for the `#/game/ROOM/vote` link. 1–3 **preset** categories, no free text. Each voter key has one vote per category, can change it while open, and can withdraw it (`seat:null`). Participants can't vote for their own seat. | Seats are real identities (kick-able, capped by max). A device token is only honest-system: private windows mint new ones, so `everyone` is labelled "not tamper-proof" in the UI. Presets avoid moderating free text. |
| E8 | **Tally is server-side, in memory**, rebuilt from SQLite on load. The host sees the live tally; others see only the ballot count until `vote_close`. Then `results` are frozen into meta and broadcast. Ties share a rank. | No bandwagon effect on the projector; the result can't be computed or faked client-side. |
| E9 | **`extend`** is host-only, **Building phase only**, +1..10 min (UI: +5). New `buildMinutes` ≤ 120 (P1 §17 Q3), else `limit_reached`. No reopening after the end (Q3). | Reopening a finished competition would undo final pushes, the overlays and an open vote. Bounded by the existing cap, so the cost budget is unchanged. |
| E10 | **Export is client-side** from the bytes and thumbnails a spectator already holds. Offered to the host at any time and to spectators after the end (Q4). Names follow the reveal state. `.mpd`: one subfile per seat (flattened), placed in a grid by a main model. Contact sheet: a PNG drawn on a canvas in JS. | No server endpoint, no extra DO reads or egress. Spectators already receive every model (P1 §3.2), so hiding the button wouldn't protect anything. |
| E11 | Voters are a **new socket role `voter`**. They receive `stage`, `names` and `entry` frames (thumbnail + label, **no model**), but not `seat` frames. Cap: 300 voter sockets; 500 ballots per room. | A phone doesn't need 50 × 40 KB models to vote. The caps bound memory, rows written (≤ 500 × 3 categories × 10 changes) and fan-out. |

## 2. Protocol additions (normative; add to P1 §3)

### 2.1 Create (`POST /competition/create`)
`settings.anonymous?: boolean` (absent → `false` for old clients; the share dialog sends it explicitly). It is
echoed in `201.settings`, `welcome.settings` and `settings` frames.

### 2.2 Client → server

| type | fields | from | checks → effect |
|------|--------|------|-----------------|
| `extend` | `minutes` (int 1–10) | host | not Building → `invalid_state`; `buildMinutes+minutes > 120` → `limit_reached`. Else `endAt += minutes·60000` and `buildMinutes += minutes`. Then write meta (`end_at`, `build_minutes`, `purge_at`), `settings` to all, `rearm()`, quota `setEnd`. This is the `end_now` path in `applyHostCommand`. |
| `stage_set` | `view?` ∈ `grid,spotlight,reveal,vote,results`; `spotlightSeat?` (int\|null); `intervalMs?` ∈ {8000,15000,30000}; `revealCursor?` (int); `revealBy?` ∈ `anon,results` | host | Bad shape or unknown seat → `bad_request`. `view:"vote"` without an open or closed vote, or `view:"results"` without results → `invalid_state`. Setting `spotlightSeat` or `intervalMs` resets `since = now`. Entering `reveal`, or a new `revealBy`, recomputes `order` and sets `cursor = 0`. The cursor is clamped to `0..len−1`. `v++`, `stageDirty`, `stage` to all. |
| `reveal_name` | `seat` (int) \| `all: true` | host | Room not anonymous → `not_anonymous`; unknown or kicked seat → `bad_request`. Add to `revealed` (or set `all`), write meta at once (1 row), send `names` to all. |
| `vote_open` | `categories` (1–3 distinct of `overall,creative,funny,detailed,colourful,technical`), `audience` ∈ `participants,everyone` | host | phase ≠ ended → `invalid_state`; bad ids → `bad_category`. Ensure the `votes` table exists. `vote.status = open` (reopening a closed vote keeps the ballots, drops the frozen results). Write meta, `stage` to all, `entry` frames to participants and voters. |
| `vote_close` | — | host | Not open → `invalid_state`. `status = closed`, compute `results`, write meta, `stage` + `results` to all. |
| `vote_join` | `token` (`^[A-Za-z0-9_-]{22,64}$`) | pending | Counts as an auth frame (≤ 5 per socket). Voter sockets ≥ 300 → `full_voters` + close 4008. Role `voter`, key `v:`+sha256. Reply: `my_votes`, plus `entry` frames when a vote is open or closed. |
| `vote` | `category`, `seat` (int\|null) | participant (seated, not kicked) or voter | Not open → `voting_closed`; voter while audience is `participants` → `forbidden`; category not in the list → `bad_category`; seat kicked, unknown or without a model → `bad_request`; own seat → `own_build`; a new key when ballots ≥ 500 → `votes_full`; > 30 changes per key (in memory) → `throttled{retryInMs:60000}`. `INSERT OR REPLACE` (or `DELETE` for null); update the tally; reply `voted{category,seat}`; coalesced `ballots` to all, `tally` to the host. |

Participants may also send `vote` after the end. Today `updatesClosed` blocks only `model`/`thumb`/`rename`,
so `vote` must bypass the end gate.

### 2.3 Server → client

| type | fields | to |
|------|--------|----|
| `welcome` | + `stage` (below); `settings.anonymous`; + `results?` | all |
| `stage` | `v`, `view`, `spotlight{seat,since,intervalMs}`, `reveal{order:[seat],cursor}`, `vote{status:"idle"\|"open"\|"closed",categories,audience,ballots}` | all sockets, on every change (≤ 2 KB) |
| `seat` | + `anon` always. `name` **omitted** to non-hosts while hidden. | spectators |
| `joined` | + `anon`; + `myVotes?` | participant |
| `names` | `names: [{seat, name}]` (newly revealed only; full list for `all`) | all (participants too, for the ballot labels) |
| `entry` | `seat`, `anon`, `bricks`, `name?` (if revealed), `thumb?` | participants + voters, one per eligible seat on `vote_open`, `vote_join`, or `joined` while a vote exists |
| `my_votes` | `votes: {category: seat}` | voter (after `vote_join`); participant (inside `joined`) |
| `voted` | `category`, `seat` | the voter |
| `ballots` | `count` (distinct voter keys) | all, coalesced ≤ 1/s |
| `tally` | `counts: {category: {seat: n}}` | host, coalesced ≤ 1/s |
| `results` | `categories: [{id, ranking: [{seat, anon, votes, rank}]}]`, `ballots` | all on `vote_close`; in `welcome` afterwards |

Each ranking holds **every** eligible seat, including 0 votes, sorted by votes descending then `anon`.
`rank` = 1 + the number of seats with more votes, so ties share a rank.
New error codes: `limit_reached`, `voting_closed`, `own_build`, `bad_category`, `votes_full`, `not_anonymous`,
`full_voters`. Host-only checks (`role spectator && host`) cover `extend`, `stage_set`, `reveal_name`,
`vote_open` and `vote_close`; otherwise `forbidden`.

Spectator name rule, in one function `visibleName(seat, ws)`: the host, `!anonymous`, `revealed.all` or
`revealed.has(seat)` → the name; else omitted. It is used by `seatMessage` (per recipient: build two
serialisations, host and public, instead of one), `spectate` sync, `entry` and `results`.

## 3. Storage (notes/signaling `competition-room.ts`)
Schema version key `meta.schema = 2`. `ensureSchemaV2()` runs on the create path and lazily in `load()` when
`meta` exists but `schema` < 2. It is never run for unknown rooms (no writes, P1 §3.2):
```sql
-- guarded: SELECT 1 FROM pragma_table_info('seats') WHERE name = 'anon'
ALTER TABLE seats ADD COLUMN anon INTEGER;            -- legacy rows: UPDATE seats SET anon = seat WHERE anon IS NULL
CREATE TABLE IF NOT EXISTS votes (
  voter TEXT NOT NULL,            -- 'p:<seat>' | 'v:<sha256 hex of voter token>'
  category TEXT NOT NULL,
  seat INTEGER NOT NULL,
  at INTEGER NOT NULL,
  PRIMARY KEY (voter, category)
) WITHOUT ROWID;
```
New meta keys: `anonymous` (0/1), `stage` (JSON, coalesced), `revealed` (JSON `{all:bool, seats:[int]}`),
`vote` (JSON `{status,categories,audience}`), `results` (JSON), `schema`.
Kick: also `DELETE FROM votes WHERE voter = 'p:'||seat`. Votes *for* a kicked seat are skipped in the tally.
Purge: the existing `deleteAll` covers everything.
Cost (P1 §8): one migration write per legacy room; the stage ≤ 360 rows/h; votes ≤ 15 k rows per room worst case,
realistically < 200. Voter joins read ≤ 50 seat rows each. Incoming vote frames are billed 20:1. Egress to
voters (thumbnails, ~50 × 20 KB per voter) is free but takes DO wall time. **No change to the budget class.**

## 4. notes/signaling changes (WP-A2)
- `competition-logic.ts` (pure, unit-tested):
  - `parseClientMessage` handles the 7 new types; constants `MAX_VOTERS=300`, `MAX_BALLOTS=500`, `MAX_VOTE_CHANGES=30`, `EXTEND_MAX_MINUTES=10`, `SPOTLIGHT_INTERVALS`, `VOTE_CATEGORIES`.
  - `applyHostCommand` gains `extend`.
  - `validateCreate` accepts `anonymous`.
  - New: `applyStageSet(stage, patch, ctx) → {stage}|{error}`, `revealOrder(seats, results, by)`, `decideVote(args) → ok|error`, `tallyResults(votes, seats, categories)`, `pickAnon(used, max, rand)`.
- `competition-room.ts`:
  - `ensureSchemaV2`; stage/vote/revealed state loaded in `load()`; `stageDirty` in `flush()`.
  - `visibleName`; per-recipient `seatMessage`; the voter role (in the socket filters and `onGone`).
  - `ballots`/`tally` coalescing (reuse the `scheduleCounts` pattern); the handlers in §2.2.
  - `vote` bypasses the `updatesClosed` gate.
- `index.ts`: no route change. `wrangler.toml`: no binding change, no migration tag (SQLite columns and tables aren't DO class migrations).
- `README.md`: a phase 2 protocol section and the privacy note (E5, E7).

## 5. brick-play changes (WP-B2)

### 5.1 JS
- `competition.js`:
  - Role `voter`: token in `brickplay.game.<ROOM>.voter`; `vote_join` on welcome; reconnect like a spectator.
  - Methods: `extend(min)`, `stageSet(patch)`, `revealName(seat|'all')`, `voteOpen(categories, audience)`, `voteClose()`, `vote(category, seat)`.
  - `toEvent` passes the new frames through verbatim.
- `main.js`:
  - Route role `vote` → flags `competition.role = "voter"`.
  - `competitionCommand` cases for the methods above, plus:
    - `downloadText {filename, text, mime}` (Blob + `<a download>`, like `downloadStudioIo`).
    - `contactSheet {title, subtitle, entries:[{label, bricks, thumb}]}` → `drawContactSheet` in a new `contact-sheet.js`: pure `contactSheetLayout(n, width=1600)` + canvas drawing, PNG via `toBlob`, filename `kisa-ROOM.png`. A missing thumbnail draws a placeholder with the brick count.
  - Flag `reducedMotion` = `matchMedia('(prefers-reduced-motion: reduce)').matches`.

### 5.2 Elm
- `BuildGame.elm`:
  - Route role `Voter`; `parseRoute` accepts `/vote`.
  - `SeatUpdate.name : Maybe String`, `anon : Maybe Int` (`mergeSeat` keeps the old name on `Nothing`).
  - `Settings.anonymous`.
  - New events: `StageEvent Stage`, `NamesEvent`, `EntryEvent`, `MyVotes`, `Voted`, `BallotsEvent`, `TallyEvent`, `ResultsEvent`.
- New `CompetitionStage.elm` (pure):
  - `Stage`, `View`, decoder;
  - `featuredSeat : Int -> Stage -> List SeatView -> Maybe Int` (E2 formula);
  - `revealCurrent`, `seatLabel : Language -> Bool -> SeatView -> String` ("Rakennelma 7" while hidden);
  - category labels.
- New `CompetitionExport.elm` (pure): `toMpd : { title, room, entries : List { seat, label, bytes } } -> String`.
  - Each entry: `HashPayload.decodeBytes` → `Document.flattenedLines`. That needs no submodels, so names can't clash.
  - Subfile name `NN-<ascii label>.ldr`: `ä→a`, `ö→o`, `å→a`, others → `_`, ≤ 32 characters, seat-prefixed so it is unique.
  - Header `0 FILE`, `0 <label>`, `0 Name:`, `0 Author: Palikkakisa <room>`.
  - Main `kisa-<room>.ldr`: one type-1 reference per entry on a `ceil(sqrt n)` grid. The step is the max placement x/z extent + 120 LDU, computed from the placement translations.
  - Written with `LDraw.Writer.writeLines`.
- `Competition.elm`: new fields:
  - `stage`, `anonymous`, `entries`, `myVotes`, `ballots`, `tally`, `results`;
  - `remoteOpen : Bool`, `spotlightShown : Maybe (Int, Int)` (seat, modelAt applied).
- `Main.elm`:
  - **Presentation follows the stage** (`viewPresentation`): `grid` = today's view; `spotlight`/`reveal` → `viewSpotlight`; `vote` → QR of the vote link + ballot count + category chips; `results` → podium.
  - **Spotlight 3D:**
    - On each tick or stage/seat event, compute `featuredSeat`. When the seat changes: `showReadOnlyBuild` + `Core.fitView`.
    - When the same seat's model changes: re-apply at most every 10 s, without refitting (verify that `Viewport.loadDocument` keeps the camera; if not, keep it and restore).
    - `onAnimationFrameDelta SpotlightSpin` while the presentation view is spotlight or reveal → `Core.orbitCamera (dt·0.0004) 0 1` (≈ one turn per 16 s; 0 with `reducedMotion`).
  - **Host remote panel** (host role, any width; a bottom sheet under 640 px):
    - view segments;
    - spotlight prev/next/pin/auto/interval;
    - reveal prev/next/"reveal name"/"reveal all";
    - vote categories/audience/open/close + live tally;
    - **+5 min** (Building only; disabled with a hint when +5 > 120);
    - export buttons.
  - **Participant after the end:** when a vote is open, the Time's-up overlay becomes a ballot. Own build is marked "Sinun" and disabled. Results are shown when closed.
  - **Voter page** (`#/game/ROOM/vote`): waiting → ballot → "Kiitos! / Thanks!" → results.
  - **Names:** with `anonymous` and not revealed, grid cards, the inspector pill, presentation and export use `seatLabel` (also on the host device in presentation mode; the host grid shows "Nimi (Rakennelma 7)").
  - **`SettingsChanged`** with a later `endAt` while Building → toast "+5 min lisäaikaa!" for everyone.
- `ShareModal.elm`: checkbox "Piilota nimet katsojilta" (default on, Q2) → `settings.anonymous`. The vote link appears after create, next to the spectator link.

## 6. UI sketches

Projector (spectator link, presentation, follows the stage):
```
┌──────────────────────────────────────────────────────────────┐
│ 04:12  ●Rakennetaan                           ▣ 18/20   [✕]  │
│                                                              │
│                 (slowly rotating 3D build)                   │
│                                                              │
│   Rakennelma 7            ── or after reveal ──  Aino  #7    │
│   42 palikkaa                                                │
│ ▢▢▣▢▢▢▢ (strip: thumbnails, featured highlighted)   📌 / ⟳ 15s │
└──────────────────────────────────────────────────────────────┘
Vote view:   [ QR  rakenna…/#/game/K7P2X4Q/vote ]  "Äänestä puhelimella" · 23 ääntä · Luovin · Hauskin
Results:           🥈 Rakennelma 3      🥇 Aino (#7)      🥉 Rakennelma 12     (per category tab, auto-cycles)
```
Host phone (host link → `/watch`, remote sheet):
```
┌ Kisa K7P2X4Q · 04:12 [+5 min] ┐
│ Näkymä: [Ruudukko][Esittely]  │
│         [Paljastus][Äänestys] │
│         [Tulokset]            │
│ Esittely: ◀  #7 Aino  ▶  📌   │
│ Paljastus: ◀ 3/18 ▶ [Paljasta │
│   nimi] [Paljasta kaikki]     │
│ Äänestys: ☑Paras ☑Luovin ☐…   │
│  Äänestäjät: (•)Osallistujat  │
│              ( )Kaikki linkillä│
│  [Avaa äänestys] 23 ääntä     │
│  Aino 9 · #3 6 · …  (live)    │
│ [Lataa .mpd] [Lataa kuvakooste]│
└───────────────────────────────┘
```
Voter / participant ballot (phone):
```
 Luovin ▸ Hauskin            (category tabs; ✓ when voted)
 ┌────┐ ┌────┐ ┌────┐
 │img │ │img │ │img │        tap = select (tap again = withdraw); long-press = enlarge
 │ #3 │ │ #7✓│ │Sinun│ (disabled)
 └────┘ └────┘ └────┘
```

## 7. i18n (Fi / En)
| key | Fi | En |
|-----|----|----|
| stage views | Ruudukko · Esittely · Paljastus · Äänestys · Tulokset | Grid · Spotlight · Reveal · Voting · Results |
| remote | Ohjaa esitystä | Presentation remote |
| pin / auto | Kiinnitä · Vaihda automaattisesti | Pin · Rotate automatically |
| anon label | Rakennelma {n} | Build {n} |
| own build | Sinun rakennelmasi | Your build |
| reveal | Paljasta nimi · Paljasta kaikki nimet | Reveal name · Reveal all names |
| create option | Piilota nimet katsojilta (paljastetaan lopuksi) | Hide names from spectators (revealed at the end) |
| extend | +5 min · Lisäaikaa 5 minuuttia! · Enimmäisaika 120 min täynnä | +5 min · 5 more minutes! · 120-minute limit reached |
| categories | Paras · Luovin · Hauskin · Yksityiskohtaisin · Värikkäin · Teknisin | Best overall · Most creative · Funniest · Most detailed · Most colourful · Most technical |
| audience | Osallistujat · Kaikki äänestyslinkillä (ei huijausvarma) | Participants · Anyone with the vote link (not tamper-proof) |
| vote | Avaa äänestys · Sulje äänestys · Äänestä puhelimella · {n} ääntä · Kiitos äänestä! · Äänestys ei ole auki · Et voi äänestää omaasi · Äänestys alkaa pian | Open voting · Close voting · Vote on your phone · {n} votes · Thanks for voting! · Voting is not open · You can't vote for your own build · Voting starts soon |
| results | Tulokset · {n}. sija | Results · Place {n} |
| export | Lataa kaikki (.mpd) · Lataa kuvakooste (.png) | Download all (.mpd) · Download contact sheet (.png) |
| errors | Aika ehti loppua · Äänestäjiä on liikaa | Time already ran out · Too many voters |

## 8. Tests

**notes/signaling** (`npm test`):
- Unit tests (`test-competition-logic.ts`):
  - `applyHostCommand('extend')`: building ok, waiting/ended `invalid_state`, 116+5 → `limit_reached`, 115+5 ok.
  - `applyStageSet`: shapes, cursor clamp, `since` reset, `view` preconditions.
  - `revealOrder` (anon order; results ascending with ties).
  - `decideVote`: every error code, withdraw.
  - `tallyResults`: ties share a rank, kicked excluded, zero-vote seats included.
  - `pickAnon`: unique, within range.
  - `parseClientMessage` for the 7 types (bad shapes → `bad_request`).
- Integration tests (`test-competition.ts`, extend the existing suite):
  1. `extend` → `settings` to participant and spectator with `endAt + 300000`; non-host → `forbidden`; over 120 → `limit_reached`; after `end_now` → `invalid_state`.
  2. `stage_set` fan-out to spectator, participant and voter; a new spectator's `welcome.stage` reflects it (persisted after the flush or a host close).
  3. Anonymous room: the spectator `seat` has no `name` but has `anon`; the host has names; a participant's `joined` has its own name. `reveal_name{seat}` → `names` to all; a new spectator's sync contains the revealed name only; `all`. A non-anonymous room → `not_anonymous`.
  4. Voting: `vote_open` before the end → `invalid_state`. After `end_now`:
     - participant votes for another seat → `voted`; for itself → `own_build`;
     - voter with audience `participants` → `forbidden`; with `everyone` → ok; changing a vote replaces it;
     - `seat:null` withdraws; `ballots` count;
     - `tally` to the host only;
     - `vote_close` → `results` with a tie; a reconnecting voter gets `my_votes` + `results`;
     - kicking a voted-for seat removes it from the results;
     - the ballot cap via a test env override (`COMPETITION_MAX_BALLOTS=3`) → `votes_full`;
     - the change cap → `throttled`.
  5. Legacy migration: create a room with the pre-phase-2 build, using `wrangler dev --persist-to <dir>` at the old commit, then restart on the new build and connect. Expected: `anon = seat`, voting works. Make it a scripted check if practical, else a manual step in the README.

**brick-play** (`devenv shell -- make test`):
- `BuildGameTest`: `parseRoute` `/vote`; decoders for every new event; `SeatUpdate` without `name`.
- `CompetitionStageTest`: `featuredSeat` (rotation by time, pin, empty list, seat removed); `seatLabel` hidden/revealed/host-presentation.
- `CompetitionExportTest`: N entries → N+1 `0 FILE` sections; the main model has N references on the grid; the step exceeds the extents; Finnish names → ASCII + unique; `Document.parse` round trip; an empty build is skipped.
- `CompetitionTest`:
  - +5 visible only to the host while Building and disabled near the cap;
  - presentation follows `StageEvent`, and spotlight applies the featured bytes once;
  - hidden names in the grid and presentation; `NamesEvent` reveals;
  - the participant ballot after the end disables the own seat;
  - results podium order with ties.
- `competition.test.mjs`: voter `vote_join` with a persisted token; the method → frame mapping; `contactSheetLayout` (1/12/50 entries fit 1600 px wide, no overlap).
- **e2e** (`docs/plans/e2e/competition-e2e.py`, add contexts `voter`, `projector`):
  - The host creates an anonymous competition; the projector (spectator) is in presentation mode.
  - Host **+5 min** → participants' and projector timers jump by 5:00 (±2 s).
  - Host spotlight pin seat → the projector shows the 3D canvas with "Rakennelma n"; the screenshot has no participant name anywhere in its DOM.
  - End → vote open (audience everyone) → p1 votes for p2, p2's own card is disabled, the voter votes → the projector shows "3 ääntä" → close → podium.
  - Reveal: next ×2 → reveal name → the projector DOM contains the name only now.
  - Spectator downloads `.mpd` (check the `0 FILE` count) and the PNG (non-empty, image/png).
  - Screenshots `11-spotlight.png`, `12-ballot-phone.png`, `13-podium.png`, `14-reveal.png`.

## 9. Acceptance criteria
1. The host taps +5 min while building: every client's timer extends within 2 s and building stays unlocked. The button is disabled at the 120 min cap and outside Building; the server enforces both.
2. A projector on the spectator link in presentation mode follows the host's phone within 1 s. Spotlight auto-rotates every N s with a slowly turning 3D build; a pin holds one build; two projectors show the same build.
3. In an anonymous competition no participant name appears in any frame received by a non-host spectator, voter or other participant until revealed (verified on the wire in the integration tests). Reveal steps forward/back; names appear only on "reveal name/all".
4. Voting: one ballot per seat (participants) or per device token (everyone mode); no self-votes; changing and withdrawing work; nobody but the host sees counts before close; the podium shows ties correctly; voter identities are never sent to anyone.
5. Export: `.mpd` opens in brick-play/brick-studio (and LDCad/LeoCAD) with every final build in a grid, labelled per the reveal state; the contact sheet PNG shows every thumbnail with its label.
6. Existing rooms created before deploy keep working (migration); P1 acceptance criteria still pass; both test suites are green.
7. The cost stays within P1 §8: stage writes are coalesced (≤ 1 per 10 s) and there are no server-side timers per spotlight rotation.

## 10. Work split (≤ 2 agents in parallel)
- **WP-A2 (notes/signaling)**: §2–§4 and the notes tests in §8. Order: extend → schema v2 + anon + stage → reveal/names → voting.
- **WP-B2 (brick-play)**: §5–§7 and the brick-play tests in §8. Order: extend UI → export (independent of the server) → stage + remote + spotlight → anonymity/reveal → voting UIs.
- They run in parallel against §2. Neither edits the other repo. WP-B2 tests against a mock first (`competition.test.mjs`, Elm decoders) and runs the e2e last against `wrangler dev` from WP-A2's branch.
- **Safer sequential alternative:** do F5 + F4 first (small, low risk, ship-able), then F0 + F1 + F2, then F3. Each step is a pair of commits (server, client) and an e2e run.
- Integration: P1 §10 steps, plus the e2e additions in §8. Deploy is user-approved (no new migration tag; the SQLite schema migrates lazily).

## 11. Open questions (with recommendation)
1. **Who votes?** Recommended: default *participants only* (seat = identity, robust), with an opt-in *anyone with the vote link* for parents and the audience, labelled "not tamper-proof". Alternative: participants only, which drops the voter role (≈ −30 % of F3).
2. **Hide names by default?** Recommended: **on** by default for new competitions (children's privacy and fairer votes); the host still sees names. Alternative: opt-in.
3. **Extend after the end?** Recommended: **no**, building phase only. Reopening interferes with final saves and voting. Alternative: allow within 2 min after the end, if no vote has been opened.
4. **Who can export?** Recommended: the host at any time; spectators after the end, with names as currently revealed (they already hold the data). Alternative: host only (cosmetic, since spectators receive every model anyway).

## User decisions (2026-12-20, normative — override the sections above where they conflict)
- **F3 Voting: dropped for now.** Do not implement voting; remove voting from Stage (F0) fields, protocol, UI and tests. Reveal ordering by votes does not apply.
- **Names: host toggle.** Instead of a create-time-only "anonymous" setting, the host can switch participant names **on or off at any time** (host control, phone or desktop). While off, the server withholds names from spectators and other participants (neutral random "Rakennelma N" labels as planned); the host always sees names. Default for new competitions: **off (hidden)**, for kids' privacy — the host turns them on to reveal. Turning names on reveals all at once; per-seat reveal stepping is optional (keep only if it stays S-sized). Export follows the current toggle.
- **+5 min: only while building.**
- **Export:** host any time; spectators after the end.
- **Order: staged.** Stage 1 = F5 (+5 min) + F4 (export). Stage 2 = F0 Stage + F1 Spotlight + F2 names toggle/reveal. Each stage is reviewed (code review + e2e) before the next starts.

## Stage 1 client notes (brick-play, 2026-12-20)
No protocol deviation: the client sends `{type: "extend", minutes: 5}` (host only) and handles `settings`,
`limit_reached` and `invalid_state` as in §2.2. Client-side choices:
- **+5 min** is in the host's grid header and in the host's own presentation header, only while Building; disabled
  (with a hint) when `buildMinutes + 5 > 120`. The toast "Lisäaikaa N minuuttia!" / "N more minutes!" fires on a
  `settings` frame with the same `startAt`, more `buildMinutes`, a later `endAt` and still building (so `start_now` is not
  mistaken for an extension). `invalid_state` toasts "Aika ehti loppua" only when the local phase is already Finished.
- **Export** buttons ("Lataa kaikki (.mpd)", "Lataa kuvakooste (.png)") are in the grid header: host any time,
  spectators after the end, only when some seat has a build. Labels are the names as currently shown (stage 2 adds the
  names toggle). `competitionCommand` gained `extend {minutes}`, `downloadText {filename, text, mime}` and
  `contactSheet {filename, title, subtitle, locale, entries: [{label, detail, thumb}]}`; JS adds the date and the host
  name as footer.
- `CompetitionExport.fileLabel` also folds other common accented letters (é, ü, š, ž, …) to ASCII, not only ä/ö/å.
- The contact sheet is a white 1600 px sheet, up to 6 columns (≤ 640 px cards, centred), thumbnails letterboxed
  (never cropped), a placeholder with the seat/brick line when a thumbnail is missing.
- e2e (`e2e/competition-e2e.py`, notes `c30b6af`): **32/32**. New checks: extend button only for the host; `settings`
  with `buildMinutes` 8; participant and host timers +5:00; the toast; no spectator export while building (host has it);
  spectator `.mpd` after the end (main + one `0 FILE` per build, every build referenced); the contact sheet is a PNG.
  Screenshots `15-host-extend.png`, `16-contact-sheet.png` (stage 2 keeps 11–14 as planned).

## Stage 2 client expectations (brick-play, draft 2026-12-20 — the server notes win where they differ)
What the stage 2 client will send and read, so both sides can line up. The client decodes leniently and will be
adapted to the "Stage 2 server notes" once they exist.
- Host → server: `stage_set {view?: "grid"|"spotlight", spotlightSeat?: int|null, intervalMs?: 8000|15000|30000}`
  (§2.2 without the reveal/vote fields), and `names_set {shown: bool}` for the names toggle.
- Server → all: `stage {v, view, spotlight: {seat: int|null, since, intervalMs}}`, also as `welcome.stage`. Unknown views
  are shown as `grid`.
- Names state: read from `stage.namesShown`, `welcome.namesShown`, `settings.namesShown` or a `names {shown, names:
  [{seat, name}]}` frame (whichever the server sends). Turning names off makes non-host clients drop the names they
  hold; turning them on fills them from `names` (or the next `seat` frames).
- `seat` (+ `joined`): `anon` (display number) always; `name` omitted to non-hosts while hidden. The client labels a
  seat without a name "Rakennelma {anon}" / "Build {anon}" (falls back to the seat number without `anon`).

## Stage 2 server notes (notes/signaling `claude/competition-room`, 2026-12-20 — normative for stage 2)
Implements the client expectations above; per-seat reveal (`reveal` view, `reveal_name`, `revealed`) and everything
voting are **not** implemented. Names state lives in one place: `settings.namesShown`.
- **Create:** `settings.namesShown?: boolean`. Absent → `true` (a stage-1 client requires `name` in `seat`/`joined`,
  so the server can't hide names from it). **The stage-2 share dialog must send `namesShown: false` explicitly** to get
  the default "hidden" competition. Not a boolean → `400 bad_request`. Echoed in `201.settings`, `welcome.settings` and
  every `settings` frame. Rooms created before stage 2 read as `namesShown: true`.
- **Host → server `names_set {shown: bool}`** (host only, else `forbidden`; not a bool → `bad_request`; allowed in any
  phase; idempotent). Effect: meta written at once (privacy state is never coalesced), then
  `names {shown, names: [{seat, name}]}` to every spectator socket — the full list of non-kicked seats when shown (and
  always to the host), `names: []` to non-hosts when hidden — then `settings` (with the new `namesShown`) to all sockets
  incl. participants. Non-host clients drop the names they hold when `namesShown` turns false.
- **After `host_ok`** the server sends the host `names {shown, names: [...all non-kicked seats...]}` (the spectate sync
  ran before host_auth, so it was public).
- **Withholding** (one function `nameVisible`: host or `namesShown` → name): `seat` frames are serialised per recipient
  (host / public); while hidden a non-host `seat` frame has no `name` (spectate sync, joins, models, thumbs, online
  flips). A rename while hidden goes to hosts only. `joined` always carries the participant's own name. Participants
  never receive other seats. `seat_removed`/`counts` carry no names.
- **`anon`:** every `seat` and `joined` frame carries `anon` — a random display number 1..maxParticipants, unique among
  non-kicked seats, fixed at seat creation (stored in `seats.anon`; legacy rows get `anon = seat`).
- **Host → server `stage_set {view?: "grid"|"spotlight", spotlightSeat?: int|null, intervalMs?: 8000|15000|30000}`**
  (host only). At least one field; any other `view` / interval / non-int seat → `bad_request`; `spotlightSeat` not an
  existing non-kicked seat → `bad_request`. Setting `spotlightSeat` or `intervalMs` resets `since = server now`.
  Every accepted `stage_set` does `v++` and broadcasts.
- **Server → all sockets `stage {v, view, spotlight: {seat: int|null, since, intervalMs}}`**, and the same object (without
  `type`) as `welcome.stage`. Default `{v: 0, view: "grid", spotlight: {seat: null, since: createdAt, intervalMs: 15000}}`.
  Kicking the pinned seat unpins it (`seat: null`, `since = now`, `v++`, broadcast). Stage writes are coalesced: they
  ride the 10 s flush timer and are also flushed on `end_now`, a host socket closing, a participant leaving and the
  alarm.
- Storage: `meta.schema = 2`, `seats.anon` added by a guarded `ALTER TABLE` (lazy migration on load of a pre-stage-2
  room), meta keys `names_shown`, `stage`.
- Client rule for `stage.v`: apply every `stage` frame in arrival order (frames on one socket are ordered); don't drop
  one with a smaller `v` — after an eviction before the coalesced write, `v` restarts from the last written value.
- Host commands keep today's conventions: no `seq`/`frame` on their errors; per-socket budget 10 frames burst
  (+10/s), so a remote UI should not fire more than ~10 taps at once.

## Stage 2 client notes (brick-play, 2026-12-20)
Follows the server notes above with no protocol deviation. The share dialog (and `createCompetition`) always sends
`settings.namesShown` (false by default). The host sends `stage_set` (only valid fields; empty or bad patches are not
sent) and `names_set {shown}`. Every `stage` frame is applied in arrival order (no `v` check). Names come from
`settings.namesShown` (welcome/settings) and `names` frames; a welcome without the flag (pre-stage-2 server) shows names.
- **New module `CompetitionStage.elm`** (pure): stage decoder (unknown views → grid), `featuredSeat` (E2; a pin
  holds while the seat exists, else rotation over seats with a build ordered by `anon`), `neighbour` for prev/next,
  and the neutral "Rakennelma N" / "Build N" label (`anon`, else the seat number).
- **Presentation follows the stage** after the waiting lobby: `spotlight` shows the featured build full-screen in 3D
  (`showReadOnlyBuild`; `Core.fitView` once the viewport has bounds, since bounds are unknown until parts load; a newer
  model of the same seat reloads at most every 10 s, keeping the turning camera), turning at 0.0004 rad/ms via
  `Core.orbitCamera` (off with `prefers-reduced-motion`), with the label, bricks, a thumbnail strip with the featured
  build marked, and pinned / "⟳ N s". Outside presentation the grid doesn't follow the stage.
- **Host remote**: a "Ohjaa esitystä / Presentation remote" header button opens a panel (a fixed bottom sheet under
  640 px): Grid/Spotlight, previous/next (pins the neighbour), pin/auto, interval 8/15/30 s, and the names switch.
- **Names hidden**: non-hosts drop held names and show the neutral label in the grid, inspector, lobby, spotlight and
  export; the host's grid shows "Aino #1 (Rakennelma 2)", but the host's presentation and export are neutral, and
  the contact sheet omits seat numbers. A participant sees their own name in the timer pill.
- **Not built**: per-seat reveal stepping (not on the server either), a per-card "pin this" button for the host.
- e2e (`e2e/competition-e2e.py`, notes `deebaf2`): **48/48**. New checks: spectator seat frames carry `anon`, never
  `name`; neutral spectator grid; host sees name + neutral label; participant sees own name; remote host-only;
  projector follows grid → spotlight within ~1 s with a neutral label and no name in its DOM; next → pin broadcast,
  the same pinned seat on two spectators; bottom sheet at phone width; names on → `names` frame with every seat and
  the name on both projectors; back to grid; the `.mpd` carries the names once shown. Screenshots `11-spotlight.png`,
  `12-host-remote-phone.png`, `13-spotlight-pinned.png`, `14-names-shown.png`.
