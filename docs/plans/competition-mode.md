# Plan: authoritative Competition mode ("Kisa")

Status: plan for branch `claude/share-game` (brick-play PR #2) + a new Durable Object in
`notes/signaling`. Two work packages run in parallel against the protocol in §3 and the payload
spec in §4: **WP-A** (notes/signaling) and **WP-B** (brick-play). §10 is the sequenced integration.

## 1. Decisions

| # | Decision | Rationale |
|---|----------|-----------|
| D1 | New SQLite-backed DO class `CompetitionRoom` (binding `COMPETITIONS`, migration tag `v3`), one per competition, `idFromName(ROOM.toUpperCase())` in its own namespace. | Server-authoritative seats, clock, starter kit and final builds that survive host reloads; no clash with WebRTC `Room` ids. |
| D2 | Participants and spectators use **plain WebSocket** (hibernation API); no WebRTC for competitions. | Spectators see everyone at any time, any number of them, no single-broadcaster limit, no TURN. |
| D3 | Created explicitly by `POST /competition/create` from the share dialog ("Luo kisa"). Settings **and the starting payload (board + kit)** live on the server; links carry no settings and no payload. Settings change only via host `start_now` / `end_now`. | No hijack (409 on existing id); editing a URL cannot change kit or time. |
| D4 | **Host key**: 32-char base64url random made in the browser, stored as SHA-256 hex. Sent only in a WS message (`host_auth`), never in a query string. | Spectator link is safe to project; host actions need the key. |
| D5 | **Seat token**: 32-char base64url per device per room in localStorage `brickplay.game.<ROOM>.token`, stored as SHA-256 hex. Returning token reclaims its seat; disconnects never free seats; only host `kick` does. | "When it is full, it is full." |
| D6 | **Server time is the only clock.** DO rejects `model`/`thumb` when `now > endAt + GRACE_MS` (5000) and new seats when `now > endAt`. `welcome`/`joined`/`settings` carry `now`; client offset = `now - Date.now()`. | "When time is up, time is up." |
| D7 | **Kit enforcement is server-side.** The DO decodes the starter at create and every submitted build (TS port of `Studio.HashPayload` decoding, §4) and rejects set-mode builds that exceed the kit or alter the glued base (`error rejected_build` + `resync`). Server computes `bricks` itself. Free competitions: well-formedness + size only. Shared fixtures keep the Elm and TS codecs in lockstep. | Participants cannot widen their kit by editing URLs or messages. |
| D8 | Builds kept: last **accepted** model + thumbnail per seat in SQLite until purge at `endAt + 7 days`. | Final builds frozen and kept. |
| D9 | Traffic: model ≤ 1 / 3 s per participant (client throttle; server floor 2 s), thumbnail ≤ 1 / 15 s only after a model change, never on camera moves; base64 instead of JSON int arrays; thumbnails 256 px webp q0.5. | Free plan budget (§8). |
| D10 | Max participants 1–50; spectators ≤ 200 per room. | Initial sync size, fan-out CPU. |
| D11 | Remove the PR #2 game additions from `share.js` (`maxViewers`, `welcome`, `rejected`, `acceptedCount`, `room_full`, `Viewer.onControl`, `'game'` msg), main.js (settings segment in `#/game`/`#/grid` regexes, game branches) and Ports (`gameClockOffset`) plus their tests. Rinnakkaisleikki (`#/play` + `#/grid`) and live crafting (`#/watch`) stay as on `main`. | Dead once competitions don't use WebRTC. |
| D12 | Names: prompt on competition participant links when none is stored (`brickplay.playerName`, global); 1–24 chars after trim, control chars stripped, duplicates allowed (seat number disambiguates). Also seed `participantName` for `#/play` participants from it (no prompt). | Fixes "everyone is Rakentaja". |

## 2. URLs (brick-play hash routes)

PR #2's `#/game/ROOM/MAX.START.MIN/b/...` and `#/grid/ROOM/MAX.START.MIN` are dropped (unreleased).

| Who | Hash | Notes |
|-----|------|-------|
| Participant | `#/game/ROOM` | Board + kit come from the server (`welcome.starter`, then `joined.model`). Any trailing `/b/...` is **ignored**. The hash is not rewritten with the build (server holds it). |
| Spectator | `#/game/ROOM/watch` | Read-only grid. With `brickplay.game.<ROOM>.host` in localStorage it auto-authenticates as host. |
| Host | `#/game/ROOM/host/HOSTKEY` | JS stores the key in localStorage, then `replaceState`s to `#/game/ROOM/watch`. |

`ROOM`: 7 chars from `ABCDEFGHJKLMNPQRSTUVWXYZ23456789` (existing generator); server accepts `^[A-Za-z0-9]{4,16}$`, uppercased, `CREATE` reserved.
main.js regex: `^#\/game\/([A-Za-z0-9]{4,16})(?:\/(watch|host)(?:\/([A-Za-z0-9_-]{22,64}))?)?(?:\/.*)?$` (no 2nd group → participant).

## 3. Wire protocol (normative)

Base `VITE_SIGNALING_URL` (default `https://broadcast-signaling.palikkaharrastajat.workers.dev`); origins via existing `isAllowedOrigin` (rakenna already allowed).
"Payload" below = **uncompressed** `BF` v1 bytes (what `HashPayload.encodeBytes` / `Link.*Hash` return; *not* the deflated URL form), base64 **standard** alphabet with padding.

### 3.1 `POST /competition/create`
```json
{ "roomId": "K7P2X4Q", "hostKey": "<32 base64url>",
  "settings": { "maxParticipants": 20, "startAt": 1766152800000, "buildMinutes": 15 },
  "starter": "<payload base64, ≤ 40000 chars>" }
```
Validation (Worker): body ≤ 48 KB; roomId as §2; hostKey `^[A-Za-z0-9_-]{22,64}$`; maxParticipants int 1–50; buildMinutes int 1–240; startAt int with `now - 60 s ≤ startAt ≤ now + 30 d` (client sends `max(start, now)`); starter decodes (§4) and: mode Free → `kind:"free"`; mode Puzzle **with** kit block → `kind:"set"`; Puzzle without kit block → 400 `bad_starter`.
Responses (CORS as `/collab/create`): `201 {"ok":true,"roomId","kind","settings":{maxParticipants,startAt,endAt,buildMinutes},"now"}`; `400 {"error","code":"bad_request"|"bad_starter"}`; 403; 405; `409 {"code":"exists"}` (client retries with a fresh id, ≤ 3).

### 3.2 WebSocket `GET /competition/:roomId`
No query params. DO always accepts the upgrade (browsers can't read handshake status); unknown room → `error not_found` + close 4004, **no storage writes**. Keep-alive: client text `ping` every 25 s → `pong` via `setWebSocketAutoResponse`. Sockets start `pending`. JSON text frames ≤ **64 KiB** (else `error too_large`); binary ignored.

**Client → server**

| type | fields | from | effect |
|------|--------|------|--------|
| `join` | `token`, `name?` | pending | Known token → resume (name ignored). Unknown: `now > endAt` → `ended`; no/invalid name → `name_required` (stay pending); active seats ≥ max → `full`; kicked token → `kicked`; else create seat. Reply `joined`. Older socket of same seat closed 4001. |
| `spectate` | — | pending | ≤ 200 else `error full_spectators` + 4008. Reply: one `seat` (full form) per non-kicked seat, then `counts`. |
| `host_auth` | `hostKey` | spectator | constant-time hash compare → `host_ok`, else `forbidden`. |
| `model` | `b` (payload base64, ≤ 40000 chars) | participant | `ended` if `now > endAt+5000`; `throttled{retryInMs}` if < 2000 ms since seat's last accepted model; identical to stored → silently accepted (no fan-out); decode/validate (§4) → failure: `error rejected_build` then `resync`; success: store, fan out `seat` with `model` + server-computed `bricks`. |
| `thumb` | `t` (`data:image/(webp|jpeg);base64,…` ≤ 60000 chars) | participant | Same end rule; floor 10000 ms; store + fan out `seat` with `thumb`. Ignored (no error) if the seat has no accepted model yet. |
| `rename` | `name` | participant | Only while `now ≤ endAt`; fan out `seat`. |
| `kick` | `seat` | host | Any time. Mark kicked, send `error kicked` + close 4003 to its sockets, fan out `seat_removed` + `counts`. Frees capacity; token can't rejoin. |
| `start_now` | — | host | Waiting only: `startAt=now`, `endAt=now+buildMinutes·60000`; `settings` to all. |
| `end_now` | — | host | Building only: `endAt=now`; `settings` to all. |

**Server → client**

| type | fields | to |
|------|--------|----|
| `welcome` | `roomId`, `now`, `kind` (`free`/`set`), `settings{maxParticipants,startAt,endAt,buildMinutes}`, `seatsTaken`, `starter` (payload base64) | first frame to every accepted socket |
| `joined` | `seat`, `name`, `resumed`, `now`, `settings`, `model?` (last accepted payload; absent → use starter), `bricks`, `modelAt?` | participant |
| `resync` | `model` (last accepted payload, or the starter if none), `modelAt?` | participant, right after `rejected_build` |
| `settings` | `now`, `settings` | all, after start_now/end_now |
| `seat` | `seat`, `name`, `online`, `bricks`, `modelAt?`, `model?`, `thumbAt?`, `thumb?` | spectators. Full on spectate; partial afterwards (`seat,name,online,bricks` always; `model`/`thumb` only when changed). Online flips send partial. |
| `seat_removed` | `seat` | spectators |
| `counts` | `seatsTaken`, `maxParticipants`, `online`, `spectators` | spectators, on change (≤ 1/s) |
| `host_ok` | — | host |
| `error` | `code`, `message?`, `retryInMs?`, `reason?`, `detail?` | any |

Error codes: `bad_request`, `too_large`, `not_found`, `full`, `full_spectators`, `ended`, `name_required`, `kicked`, `throttled`, `forbidden`, `not_joined`, `invalid_state`, `rejected_build`.
`rejected_build.reason` ∈ `malformed`, `too_many_parts`, `mode_changed`, `kit_changed`, `not_in_kit`, `kit_exceeded`, `glued_changed`, `submodels_changed`; `detail` e.g. `{"part":"3001.dat","color":4,"allowed":2,"used":3}`.
Fatal: `not_found` (4004), `kicked` (4003), `full_spectators` (4008). `full`/`ended` on join leave the socket open; client stops re-joining. Close 4001 replaced, 1001 purged.

Socket attachment: `{ role, seat?, host?, lastModelAt?, lastThumbAt? }` (`serializeAttachment`).

## 4. Payload decoding & kit validation (both WPs)

Source of truth: `vendor/brick-studio/packages/brick-frame-studio/src/Studio/HashPayload.elm` (encoder/decoder) and `src/Link.elm`.

### 4.1 Format the TS decoder must read (`decodePayload(bytes) → Decoded | {error}`)
1. `0x42 0x46`, version `0x01`, flags u8: bit0 mode (1 Puzzle), bit1 kit, bit2 glued, bit3 submodels; other bits must be 0.
2. Part dict: u8 n, n × (u8 len, ASCII) → apply `ensureDat` (append `.dat` unless name ends `.dat/.ldr/.mpd`, case-insensitive). Colour dict: u8 n, n × u16LE.
3. If glued flag: u16LE count + placements. Then u16LE loose count + placements (main model).
4. Placement: u8 partIdx, u8 colorIdx, rotation, then 3 × varint (LEB128 unsigned → zigzag) **deltas** of x,y,z; deltas accumulate from (0,0,0) and reset at the start of every placement list.
   Rotation flag byte: `mode = b >> 6`; 0 → orthogonal index `b & 0x1F` (0–23); 1 → + u16LE yaw (centi-degrees); 2 → + 3 × i16LE quaternion; 3 → malformed.
5. If Puzzle and kit flag: u8 n, n × (u8 partIdx, u8 colorIdx, u8 count).
6. If submodels flag: u8 n, n × (u8 len + UTF-8 name, u16LE glued count + placements, u16LE loose count + placements).
TS is **stricter** than Elm: out-of-range dict index, trailing bytes, truncated input, varint > 5 bytes, |coord| > 2^24, > 3000 placements total → `malformed` / `too_many_parts`.
`Decoded = { mode, parts, colors, main:{glued,loose}, kit: {part,color,count}[] | null, submodels:{name,glued,loose}[] }`, placement = `{ part, color, rot:{mode,base,yaw?,q?}, x,y,z }`.

### 4.2 Rules (`validateBuild(starter, build, kind)`)
Keys: `part.toLowerCase() + ":" + color`. A placement is a *submodel reference* when its part (lower-case) equals a submodel name in the same payload.
- **Always**: decodes; `bricks` = count of non-reference placements in main + submodels (server value, client value ignored).
- **kind `free`**: nothing else.
- **kind `set`**:
  1. `mode` Puzzle with kit block (`mode_changed` otherwise).
  2. Kit multiset equals starter kit (sum counts per key) → `kit_changed`.
  3. Glued base unchanged: multiset of glued placements (main and per submodel name) equals the starter's, comparing part key, absolute x,y,z exactly, rotation mode + base exactly, yaw/quaternion components within ±2 (re-encode rounding) → `glued_changed`.
  4. Submodel names and their glued sets equal the starter's; an **unglued** submodel reference anywhere → `submodels_changed`.
  5. Loose non-reference placements (main + all submodels) counted per key: key absent from kit → `not_in_kit`; count > kit count → `kit_exceeded` (matches `remainingForItem`: glued parts never draw from the kit).
Starter (PartialSet) may already contain loose parts; they count against the kit like any other.

### 4.3 Shared test vectors
Canonical file `brick-play/tests/fixtures/competition-payloads.json`, byte-identical copy at `notes/signaling/scripts/fixtures/competition-payloads.json`:
```json
{ "version": 1,
  "payloads": [ { "name": "set-glued-base", "b64": "...", "decoded": { "mode": "puzzle", "kit": [...], "glued": [...], "looseCounts": {"3001.dat:4": 1}, "submodels": [], "bricks": 5 } } ],
  "cases": [ { "name": "exceeds-kit", "kind": "set", "starter": "set-glued-base", "build": "set-one-too-many", "expect": "kit_exceeded" } ] }
```
Required payloads (built in Elm via `Link`/`HashPayload` from documents in the test): free empty; free with glued + loose; parts set (glued base + kit 3 keys); partial set (glued + 2 loose + kit); each rotation mode (orthogonal, yaw, quaternion) glued; submodel with glued reference; builds: within kit, exactly kit, one over, foreign part, foreign colour, moved glued part, removed glued part, kit count edited, mode flipped to free, unglued submodel reference; plus malformed bytes (truncated, bad magic, bad index, trailing byte) as raw b64.
- **Elm** (`tests/CompetitionPayloadTest.elm`): for every non-raw payload the test re-builds the document, asserts `encodeBytes` == fixture bytes, and asserts decode → expected `decoded` summary. Fixture bytes are bootstrapped by running the test and pasting the actual values. `scripts/gen-competition-fixtures.mjs` turns the JSON into `tests/CompetitionFixtures.elm` (Elm can't read files); `make check-fixtures` (added to `make check`) fails if it is stale.
- **TS** (`scripts/test-brick-payload.ts`): decode every payload → match `decoded`; run every case → match `expect`; if `../../brick-play/tests/fixtures/competition-payloads.json` exists, assert byte-equality with the local copy (skip otherwise).

## 5. WP-A — notes/signaling

- `src/brick-payload.ts` (new, pure): `decodePayload`, `validateBuild`, `kitKey`, `bricksOf`, base64 helpers (§4).
- `src/competition-logic.ts` (new, pure): constants (`MAX_PARTICIPANTS=50`, `MAX_SPECTATORS=200`, `MAX_FRAME=65536`, `MAX_MODEL_B64=40000`, `MAX_THUMB=60000`, `MODEL_FLOOR_MS=2000`, `THUMB_FLOOR_MS=10000`, `GRACE_MS=5000`, `PURGE_AFTER_MS=7d`, `FLUSH_DELAY_MS=3000`), `validateCreate(body, now)` (incl. starter kind), `sanitizeName`, `phaseAt`, `parseClientMessage`, `checkThrottle`, `nextAlarm`.
- `src/competition-room.ts` (new): `CompetitionRoom extends DurableObject<Env>`:
  - constructor: schema (§5.1), ping/pong auto-response, load meta + decoded starter into memory (re-decode on wake).
  - `fetch`: POST → create (409 if `host_key_hash` exists; set purge alarm); GET+Upgrade → accept, `welcome` or `not_found`.
  - message/close/error handlers per §3; `model` path: size → throttle → equality → `decodePayload` → `validateBuild` → store/fan-out, or `rejected_build` + `resync`.
  - **Write coalescing**: accepted model/thumb go to an in-memory dirty map + immediate fan-out; one `UPDATE` per dirty seat in `alarm()` (`setAlarm(now+FLUSH_DELAY_MS)` if none earlier); synchronous flush on `end_now`, participant close and the `endAt+GRACE_MS` alarm.
  - `alarm()`: flush; `now ≥ purge_at` → close all 1001 `purged`, `storage.deleteAll()`; else re-arm `min(flush, endAt+GRACE if future, purge_at)`. `end_now` moves `purge_at`.
- `src/index.ts`: export class, `Env.COMPETITIONS`, routes `POST /competition/create` (origin, ≤ 48 KB, `validateCreate`, forward, `ensureCors`) before `GET /competition/:id`.
- `wrangler.toml`: binding + `[[migrations]] tag="v3" new_sqlite_classes=["CompetitionRoom"]`.
- `package.json` test: append `node --test --experimental-strip-types scripts/test-brick-payload.ts scripts/test-competition-logic.ts` and `node --experimental-strip-types scripts/test-competition.ts`.
- `README.md`: "Competition rooms" section; fix the stale default-origins list (code has no localhost defaults; local dev uses `--var ALLOWED_ORIGINS:"http://localhost:5175 http://127.0.0.1:5175"`).

### 5.1 Storage schema
```sql
CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
-- room_id, host_key_hash, kind, starter (base64), max_participants, build_minutes,
-- start_at, end_at, created_at, purge_at
CREATE TABLE IF NOT EXISTS seats (
  seat INTEGER PRIMARY KEY,        -- 1-based, never reused (max+1, kicked included)
  token_hash TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL, joined_at INTEGER NOT NULL, kicked INTEGER NOT NULL DEFAULT 0,
  bricks INTEGER NOT NULL DEFAULT 0,
  model TEXT, model_at INTEGER,    -- last ACCEPTED payload base64
  thumb TEXT, thumb_at INTEGER
);
```

### 5.2 WP-A tests
- `test-brick-payload.ts`: §4.3 fixtures (hand-built TS vectors via a test-only encoder until WP-B's fixture file lands, then the shared file).
- `test-competition-logic.ts`: validateCreate bounds (max 0/51, minutes 0/241, start past/far, bad key/id, bad starter, puzzle without kit), sanitizeName, parseClientMessage (unknown type, oversize, bad base64), phaseAt, throttle, nextAlarm.
- `test-competition.ts` (integration like `test-phase2.ts`: reuse `BASE_URL` or spawn `wrangler dev --port 8791 --ip 127.0.0.1`; no Origin header):
  1. create 201 / 409 / 400s / 403. 2. unknown room → `not_found` 4004. 3. `name_required` → join → `joined{seat:1}`; same token elsewhere → `resumed`, old socket 4001. 4. max=2: third token `full`; disconnect seat 1, fourth still `full`; seat 1 rejoins. 5. late spectator gets `welcome` (with starter) + full `seat`s incl. model/thumb; live model reaches two spectators; online flips. 6. throttle → `throttled.retryInMs>0`. 7. host auth/kick/forbidden; kicked token can't rejoin; capacity freed. 8. `end_now` → `settings`; after 5.5 s `model` → `ended`; new token → `ended`; resumed token gets frozen model. 9. persistence after all sockets closed ≥ 4 s. 10. **set competition**: within-kit build accepted (bricks server-computed); over-kit / foreign part / moved glued part / mode flip → `rejected_build` with right `reason` followed by `resync` carrying the last accepted model; spectators receive nothing for rejected builds. 11. free competition accepts any well-formed build, rejects malformed. 12. too_large; existing suites still pass.

## 6. WP-B — brick-play

### 6.1 JS
- `competition.js` (new; injectable `WebSocket`, timers, `now`, `storage`, `fetch`):
  `CompetitionClient({ signalingUrl, roomId, role: 'participant'|'spectator', hostKey?, captureThumb?, onEvent })`
  - reconnect backoff 1 → 15 s; ping 25 s.
  - Participant: on every `welcome` sends `join{token,name}` (token created once via `crypto.getRandomValues`, name from `brickplay.playerName` if any). `joined` → store name. `name_required` → emit, wait `setName(name)` → store + re-join. `full`/`ended` → stop re-joining. `kicked` → delete token, no reconnect.
  - `pushModel(bytes, {final})`: base64 encode; keep latest; leading edge then trailing at ≥ 3000 ms; `final` ASAP; on `throttled` resend latest after `retryInMs`; nothing after `ended`. On `rejected_build` drop pending latest (the Elm resync will push again).
  - Thumbs: send when model changed since last thumb and ≥ 15 s since last; once after first accepted model; with `final`. `captureThumb` (main.js): 256 px webp q0.5, retry q0.35 if > 60000 chars, else skip.
  - Spectator: `spectate` on `welcome`, then `host_auth` if key; `kick`, `startNow`, `endNow`.
  - `onEvent`: server messages verbatim except `starter`/`model` base64 → `bytes` int arrays (`welcome.starterBytes`, `joined.bytes`, `resync.bytes`, `seat.bytes`); plus `{type:'status',state}`.
  - exports `bytesToBase64`, `base64ToBytes`, `createCompetition(signalingUrl, {settings, starterBytes}, deps)` (ids, POST, 409 retry ×3, stores host key).
- `main.js`: `#/game` branch (§2); `#/play`/`#/grid` back to `main` form; host-key redirect; flags `playerName`, `competition: {roomId, role} | null`; participants boot with an empty locked board (ignore URL payload); no `setUrlHash` rewriting for competitions.
- `share.js` + `tests/share.test.mjs`: revert PR #2 additions (D11).

### 6.2 Ports
Remove `gameClockOffset`. Add `competitionCommand : Json.Encode.Value -> Cmd msg` (`{cmd:"create",settings,starter:[Int]}`, `{cmd:"model",bytes,final}`, `setName`, `rename`, `kick`, `startNow`, `endNow`, `{cmd:"fullscreen",on}`) and `competitionEvent : (Json.Decode.Value -> msg) -> Sub msg` (§3 server messages with bytes, plus `status`, `created{roomId,hostKey}`, `createFailed{error}`).

### 6.3 Elm
- `BuildGame.elm`: drop `encode/decode/fromHash`; keep `Settings`, `Phase`, clocks. Add `Schedule`, `phaseOf`, `Route` + `parseRoute`, `Event` + `eventDecoder` (Welcome incl. kind + starterBytes, Joined, Resync, SettingsChanged, Seat with `Maybe` partial fields, SeatRemoved, Counts, HostOk, Error{code,reason,retryInMs}, Status, Created, CreateFailed), `sanitizeName`, `fitGrid {count,width,height,aspect,labelPx,gap} → {cols,cardWidth}`, max clamp 1–50.
- `Main.elm`:
  - Replace `game`/`gameClockOffset` with `competition : Maybe Competition` = `{ room, role (CParticipant|CSpectator|CHost), kind, schedule, clockOffset, conn, seat, status (Connecting|NeedName|Seated|Full|Ended|Kicked|NotFound), seats : Dict Int SeatView, counts, nameDraft, presentation, viewport }`, `SeatView = { seat, name, online, bricks, bytes, thumbnail, modelAt }`. Competitions don't set `reverseParticipantRoom`/`reverseHostRoom`.
  - `applyPayload : HashPayload.Payload -> Model -> (Model, Cmd Msg)` factored from `init` (document, `free`, `inventory` = full kit, glue editable only if free). Used on `Welcome` (starter, before seated), `Joined` (`bytes` if present else starter) and `Resync` (+ toast "Rakennelma palautettiin viimeisimpään hyväksyttyyn versioon" / "Your build was restored to the last accepted version").
  - Msgs: `CompetitionEvent Value`, `NameDraftChanged`, `SubmitName`, `KickSeat Int`, `StartNow`, `EndNow`, `TogglePresentation`, `GridResized Int Int`, `CreateCompetition`, `NewCompetition`.
  - `gameLocked`: participant locked unless `Seated` and `phaseOf (nowMillis + clockOffset)` is `Building`; keep `updateApp` guard and the end-transition tick (`final=True` push, clear selection). The counted dock stays the client-side kit lock (unchanged).
  - Push `{cmd:"model", bytes = liveHash}` on document change while seated (not on camera change).
  - Views: name prompt modal; overlays Connecting / Full / Ended / Kicked / NotFound / Waiting / Time's up ("Rakennelmasi on tallennettu"); timer pill; `viewCompetitionGrid` (header with online/seats/max, phase pill, host Start now / End now, presentation toggle, copy participant link; cards by seat with name `#n`, bricks, offline dim, host kick with confirm; click → inspect via refactored `viewInspectedParticipant {name, bytes}`; shared card fn with the Rinnakkaisleikki grid). Presentation mode: fullscreen, dark, big timer (≥ 8vh), `fitGrid` from `Browser.Events.onResize` + initial `getViewport`, Esc exits.
  - `#/play`: `participantName` from flags `playerName`.
- `ShareModal.elm`: Game kind keeps settings (max 1–50) and base picker (Free / PartsSet / PartialSet); "Luo kisa / Create competition" → `{cmd:"create", starter = payloadFor (effectiveGameBase) …}`. Model: `gameCreated : Maybe {roomId,hostKey}`, `gameCreating`, `gameError`; Msgs `GameCreating`, `GameCreated`, `GameCreateFailed`, `ResetGame`. After creation inputs are locked and the dialog shows participant link `#/game/ROOM` (QR + copy), spectator link, host link ("keep secret"), "Open host view". `gameParticipantUrl`, `gameSpectatorUrl`, `gameHostUrl`.

### 6.4 WP-B tests
- **Early deliverable**: `tests/fixtures/competition-payloads.json` + `CompetitionPayloadTest.elm` + generator + `make check-fixtures` (§4.3); hand the JSON path to WP-A as soon as it is green.
- `BuildGameTest.elm`: parseRoute (participant with/without ignored `/b/...`, watch, host, bad ids, `#/play` not matched), phaseOf with offsets, eventDecoder for every server message (partial `seat`, unknown type tolerated), sanitizeName, fitGrid (1/12/50 seats at 1920×1080 and 390×844 fit; cols monotone).
- ShareModal: URLs after `GameCreated`; locked inputs; clamp 50; create command carries the chosen base payload.
- `PlayTest.elm`: participant locked before `Joined`, unlocked while Building, locked + final push after end; `Welcome` set-starter gives counted dock from server kit even if the URL had a different `/b/` payload; `Resync` replaces the board; Full overlay; spectator partial-seat merge (thumb kept when only model changes); SeatRemoved.
- `tests/competition.test.mjs`: join on welcome w/ stored token+name; token reused across reconnects; name_required → setName; throttle burst (10 pushes/1 s → leading + trailing latest); final bypass; throttled retry; rejected_build drops pending; thumbs only after change and ≥ 15 s; no re-join after `full`; kicked clears token; spectator `spectate`+`host_auth`; base64 round-trip; `model`/`starter` → bytes; `createCompetition` 409 retry + host key stored.
- `make test` green.

## 7. Acceptance criteria
1. Host creates a competition in the share dialog; participant/spectator/host links appear; an existing id can't be reused (409).
2. Spectators opening `#/game/ROOM/watch` any time see every seated participant (thumbnail, name, server-counted bricks); many spectator tabs work; host reload loses nothing.
3. With max N the (N+1)-th device gets "Kisa on täynnä" even after others disconnect; a returning browser reclaims seat and build.
4. Building locked before start / after end by server time (device clock ±10 min skew still correct); server rejects updates after `endAt+5 s` and new seats after `endAt`; final builds visible 7 days.
5. **Set competitions**: participants get board + kit from the server; changing the URL has no effect; a build with an extra/foreign part, a changed kit or a moved/removed glued part (crafted via devtools) is rejected, never shown to spectators, and the participant's board resyncs to the last accepted build with a toast. Free competitions accept any well-formed build ≤ size limits.
6. Elm and TS agree on every shared fixture; both test suites read the same JSON (byte-identical copies).
7. Name prompted once; grid shows real names.
8. Host can kick (frees seat), start now, end now; spectators without key can't.
9. Presentation mode fits 50 cards on a 1920×1080 screen without scrolling, with a big timer.
10. Camera moves send nothing; ≤ 1 model / 3 s, ≤ 1 thumbnail / 15 s per participant.
11. `#/play`+`#/grid` and `#/watch` behave as on `main`.
12. `npm test` (notes/signaling) and `devenv shell -- make test` (brick-play) pass.

## 8. Cost / throttling budget (Workers free plan)
Free: 100 k DO requests/day (incoming WS messages billed 20:1), 100 k SQLite rows written/day, 5 GB; outgoing WS free.
Worst case 50 participants × 60 min: ≤ 1200 models + 240 thumbs each → 72 k incoming ≈ **3.6 k billed requests**.
Rows written with 3 s coalescing: worst 60 k, realistic 10–20 k → ~1–3 large competitions/day on free plan. `FLUSH_DELAY_MS=10 s` → worst 18 k (cost: ≤ 10 s of build lost on eviction, healed by next push).
CPU: decoding/validating ≤ 3000 placements is sub-millisecond-ish; well inside limits. Storage ≤ ~5 MB per competition, purged after 7 days. Pings via auto-response.

## 9. Work split
- **WP-A (notes/signaling)**: §3, §4.1–4.2 in TS, §5. Starts with hand-built TS vectors; swaps to the shared fixture file when WP-B publishes it.
- **WP-B (brick-play)**: §2, §4.3 fixtures (first), §6. Develops against fakes in `competition.test.mjs`.
- Neither edits the other repo; the fixture JSON is copied by WP-A from brick-play (WP-A never edits the brick-play copy).

## 10. Integration (after both)
1. Copy fixtures, `cmp` both copies, run both suites.
2. `cd notes/signaling && npx wrangler dev --var ALLOWED_ORIGINS:"http://localhost:5175 http://127.0.0.1:5175"`; `cd brick-play && VITE_SIGNALING_URL=http://localhost:8787 devenv shell -- make dev WATCH_PORT=5175`.
3. Browser smoke: set competition (start +1 min, 2 min, max 2), two participants + third (full), late spectator, devtools-crafted over-kit model → rejected + resync, host kick, end_now, reload spectator after end.
4. Deploy: `wrangler deploy` (migration v3) **before** merging PR #2.

## 11. Open questions / risks
- Free-plan rows-written limit with several big competitions per day → Workers Paid if used at events.
- DO eviction before a flush loses ≤ 3 s; after the end the last flush is the alarm at `endAt+grace` (alternatively write-through after `endAt`).
- Glued-rotation tolerance (±2) assumes Elm decode→re-encode is near-stable for yaw/quaternion; the rotation-mode fixtures must prove it (round-trip test in Elm). If not stable, compare glued rotations by decoded matrix with epsilon.
- Submodels in set competitions are restricted to the starter's glued structure; unglued references are rejected (Play rarely creates submodels — confirm).
- Anyone on an allowed origin can create competitions; purge alarm bounds storage; rate limiting later if abused.
- Two devices → two seats (host can kick); cleared localStorage loses the seat.
- Thumbnails are client-rendered and could disagree with the model; the inspect view renders the accepted model.
- Whoever has the host link is host; `/watch` redirect limits leaks; project the spectator link.
- notes/signaling README lists localhost default origins the code lacks — docs fix only.

## 12. Addendum (orchestrator)
- WP-B: in presentation mode while the phase is Waiting (and also as a small corner badge while Building), show a large QR code + short participant link (`#/game/ROOM`) and the seat count `n / max`, so participants can join from the projector. Reuse the `QRCode` package already used by `ShareModal`.
- Work on branches: brick-play `claude/share-game` (existing, PR #2), notes `claude/competition-room` (new). Commit in logical steps with the attribution trailer `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`; do NOT push and do NOT deploy.

## WP-B deviations / notes

### Shared fixtures (§4.3) — delivered
- Files: `tests/fixtures/competition-payloads.json` (canonical), `tests/CompetitionFixtures.elm` (generated by
  `scripts/gen-competition-fixtures.mjs`; `make check-fixtures`, part of `make check`, fails when stale),
  `tests/CompetitionPayloadTest.elm` (Elm: builders → exact bytes, decode → summary, round trips) and
  `tests/competition-fixtures.test.mjs` + `tests/competition-reference.mjs` (a test-only JS decoder/validator
  written from §4.1–4.2 that independently re-derives every `decoded` summary and every case `expect`).
- Payload entry: `{ name, b64, raw, error?, decoded }`. `raw: true` = hand-made bytes (not built by an Elm
  builder). `error` (`malformed` / `too_many_parts`) is present iff `decoded` is `null`; note
  `too-many-parts` is Elm-built (`raw: false`) but has `error: "too_many_parts"`.
- `decoded` summary: `mode` (`free`/`puzzle`); `kit` (`null` without a kit block, else entries in wire order,
  `part` after `ensureDat`); `glued` = **main** glued placements in wire order, each
  `{part, color, rot, x, y, z}` with `rot` = `{mode:0, base}` | `{mode:1, base, yaw}` | `{mode:2, base:0, q:[x,y,z]}`
  (absolute coordinates); `looseCounts` = main loose placements counted by `part.toLowerCase()+":"+color`
  (submodel references included, e.g. `"wall.ldr:16"`); `submodels` = `[{name, glued, looseCounts}]` (same
  shapes); `bricks` = §4.2 count.
- Case entry: `{ name, kind, starter, build, expect }` with `expect` = `"ok"` or a `rejected_build.reason`
  (`malformed`, `too_many_parts` included); optional `note`.
- Reference-decoder strictness choices beyond §4.1 (WP-A may differ without breaking a case, except where
  a raw vector covers it): orthogonal/yaw base index 24–31 → `malformed`; kit-block index out of range →
  `malformed`; reserved flag bits (`malformed-reserved-flag`), rotation mode 3 (`malformed-rotation-mode`),
  6-byte varint (`malformed-long-varint`), bad version, bad magic, bad index, truncated, trailing byte are all
  covered by raw vectors.

### Rotation round trip (§11) — finding
- Orthogonal: exact. Quaternion: `rot-quaternion-glued` (30° Y, 45° about (1,1,1), 17° X, a half turn about a
  tilted axis where `w = 0`, a 200° turn) decodes and re-encodes to **identical bytes** in Elm, so the ±2
  tolerance is comfortably enough for anything brick-play writes.
- Yaw (mode 1): `HashPayload.encode` **never writes yaw**; a decoded yaw placement re-encodes as a quaternion
  (`rot-yaw-reencoded`). Under §4.2 rule 3 (rotation mode exact) that build is `glued_changed`; the case
  `yaw-glued-rejects-reencoded` pins this spec-literal behaviour. Starters made by brick-play never contain
  yaw, so only a hand-crafted `create` is affected (its participants could never submit). If WP-A prefers to
  compare glued rotations by decoded matrix (epsilon ~1e-3) instead, drop that one case — nothing else changes.

### Glued submodels (flaw in §4.2 rule 5 vs. the client) — mitigated in WP-B
- The client treats every member of a glued submodel reference as glued (`Document.isPlacementGlued` is
  transitive; `remainingForItem` and `Link.freeSharePayload`'s kit use it), but `HashPayload.encode` only marks
  **directly** glued placements as glued. A parts set with a glued submodel whose members are not themselves
  glued therefore encodes those members as *loose* submodel placements that are not in the kit, and the
  server would reject the starter's own content (`not_in_kit`).
- Conservative fix on the client (no protocol change): before encoding a competition starter, brick-play
  glues every transitively glued placement directly. The submodel fixture is built that way.
