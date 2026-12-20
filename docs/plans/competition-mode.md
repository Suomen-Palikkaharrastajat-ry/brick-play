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

## 13. Addendum: rate limiting (orchestrator, normative)
WP-A:
- **Edge per-IP limits** with the Workers Rate Limiting binding (`[[ratelimits]]` in wrangler.toml; verify the current config syntax in the installed wrangler's docs/types). Key = `CF-Connecting-IP` (fallback "unknown"). `POST /competition/create`: 5/60 s; competition WS upgrades: 30/60 s. Over limit → HTTP 429 `{"error","code":"rate_limited"}` (for WS: accept, send `error rate_limited` + close 4029 is not possible pre-upgrade without accepting — choose: reject upgrade with 429 before forwarding to the DO). If the binding is absent (local dev/tests), skip limiting.
- **Global quota DO** `CompetitionQuota` (singleton `idFromName("global")`, SQLite, migration in the same v3 tag): `reserve(now)` on create → max 30 creations per UTC day and max 10 *active* competitions (created, not yet past `endAt`); release/expire by endAt. Over → 429 `{"code":"quota_exceeded"}`. Limits configurable via env vars `COMPETITION_DAILY_CREATES`, `COMPETITION_MAX_ACTIVE`.
- **Per-socket limits in CompetitionRoom**: token bucket 10 msg/s burst, 60 msg/10 s sustained (ping auto-responses don't count); exceeding → `error rate_limited` + close **4029**. Max 5 `join`/`host_auth` attempts per socket (then `error rate_limited` + 4029). Pending (unjoined, unspectating) sockets: max 3 messages, then close 4029.
- **Cleanup tightening**: startAt ≤ now + 7 days (was 30); a competition with zero seats ever taken is purged at endAt + 2 h (else endAt + 7 d).
- **Optional organizer code**: if env secret `ORGANIZER_CODE` is set, create requires body field `organizerCode` equal (constant-time) → else 403 `{"code":"organizer_code_required"}` (missing) / `{"code":"organizer_code_invalid"}`. Unset → field ignored.
- Add codes `rate_limited`, `quota_exceeded`, `organizer_code_required`, `organizer_code_invalid` to §3 error list; tests for each (unit for buckets/quota logic, integration where feasible).
WP-B:
- `createCompetition` passes optional `organizerCode`; maps 429/403 codes to `createFailed{error: code}`; ShareModal shows localized messages for `rate_limited` / `quota_exceeded` ("Liian monta kisaa juuri nyt, yritä myöhemmin" / "Too many competitions right now, try again later") and, on `organizer_code_required`/`_invalid`, reveals an "Järjestäjän koodi / Organizer code" field (remember it in localStorage `brickplay.organizerCode`) and lets the user retry.
- CompetitionClient: on close 4029 back off ≥ 10 s (with jitter) before reconnecting; never tight-loop.

## 14. Addendum: TOTP organizer gate (replaces the ORGANIZER_CODE bullet of §13)
WP-A:
- Secret `COMPETITION_TOTP_SEEDS` = comma-separated `label:BASE32SEED` (label `[a-z0-9_-]{1,32}`, seed RFC 4648 base32, ≥ 16 bytes decoded). Unset/empty → no gate (field ignored). Malformed secret → create returns 500 `{"code":"server_misconfigured"}` (log it), never "open".
- Create body field `totp` (6 digits). Missing → 403 `{"code":"totp_required"}`; wrong → 403 `{"code":"totp_invalid"}`. RFC 6238: HMAC-SHA1 via Web Crypto, 30 s step, 6 digits, accept steps −1/0/+1, check against every seed, constant-time compare of the 6-char strings. Store the matching label in meta `created_by`.
- Brute-force guard (exact, in `CompetitionQuota`): count failed TOTP attempts per IP per rolling hour; ≥ 5 → 429 `{"code":"rate_limited"}` before checking the code. Log (console) when global failures exceed 50/hour; no global lockout. No replay blocking.
- `scripts/totp-new.ts` + npm script `totp:new -- <label>`: generate 20-byte random seed, print base32 seed, `otpauth://totp/Palikkaharrastajat:<label>?secret=…&issuer=Palikkaharrastajat&algorithm=SHA1&digits=6&period=30`, and the line to append to the secret; terminal QR only if a QR lib is already available (else skip, print the URI).
- Tests with RFC 6238 Appendix B SHA-1 vectors (seed "12345678901234567890"), ±1 window, multi-seed + label, missing/invalid/misconfigured, per-IP failure lockout.
- Error codes `totp_required`, `totp_invalid`, `server_misconfigured` replace `organizer_code_required` / `organizer_code_invalid`. README: enrollment + rotation/revocation steps.
WP-B:
- Replace the organizer-code UI: on `totp_required`/`totp_invalid` show a "Varmistuskoodi / Verification code" field (6 digits, `inputmode="numeric"`, `autocomplete="one-time-code"`), not persisted; `createCompetition` sends `totp`. Localized messages for invalid code and rate limit. Tests updated accordingly.

## 15. Addendum: simplify create limits when TOTP is on (orchestrator, normative)
- WP-A: the global `CompetitionQuota` create caps (daily creates / max active) and the per-IP `POST /competition/create` edge limit apply **only when `COMPETITION_TOTP_SEEDS` is unset/empty**. With TOTP configured, creation is gated only by the TOTP check and its per-IP failed-attempt lockout (§14). Everything else in §13 (WS-upgrade per-IP limit, per-socket buckets + 4029, join/host_auth attempt caps, pending-socket cap, cleanup tightening) stays unconditional. Tests: quota enforced without seeds, bypassed with seeds.
- WP-B: no change.

## WP-A deviations / notes

Implemented on notes `claude/competition-room` (not pushed, not deployed). Message names, fields, error and
close codes are as in §3/§13/§14/§15; the points below are choices where the spec was silent or a detail differs.

### Payload codec (§4) — verified against `HashPayload.elm`
- §4.1 matches the Elm encoder/decoder byte for byte (header flags, `ensureDat`, u16LE colours, glued → loose →
  kit → submodels order, per-list delta reset, zigzag LEB128, rotation layouts). All 32 shared fixture payloads
  and 36 cases pass in TS; a test-only TS encoder reproduces every Elm-built payload's bytes exactly.
- Elm details the plan doesn't state: names are UTF-8 (`getStringWidth`), not only ASCII; Elm decodes rotation
  mode 3 as a quaternion and an orthogonal index 24–31 as identity, and `encodeRotation` never writes yaw
  (mode 1). TS treats mode 3, index > 23, bit 5 set in modes 0/1, non-zero low bits in mode 2, a kit flag without
  puzzle mode, invalid UTF-8 and the other §4.1 cases as `malformed` (the encoder never produces any of them).
- Rotation compare is spec-literal (mode + base exact, yaw/quaternion ±2), agreeing with the fixture case
  `yaw-glued-rejects-reencoded`. Because such a starter could never accept a build, `POST /competition/create`
  refuses **set** starters with glued yaw placements (`400 bad_starter`). It also refuses set starters that
  violate their own kit (`validateBuild(starter, starter)` fails), which would reject every build.
- `set` check order: mode → kit → submodel names → unglued submodel references → glued base → loose counts
  (references before glued, so un-gluing a reference is `submodels_changed`, not `glued_changed`). Submodel
  references match with a port of `LDraw.Parser.normaliseName` (also against `ensureDat(name)`). Zero-count kit
  entries count as absent. `detail`: `{part,color,allowed,used}` for kit errors, `{part,color,x,y,z}` for glued.

### Room behaviour where §3 is silent
- `model`/`thumb` **before `startAt`** are ignored silently (no error, no store, no fan-out), so a client that
  echoes the starter right after `joined` sees no error toast.
- A new seat starts with `bricks = bricksOf(starter)` (not 0), so spectator cards show the glued base count.
- Names: control/format characters stripped, trimmed, **truncated** to 24 code points (not rejected); empty →
  `name_required` on join, `bad_request` on rename.
- Wrong-role messages: second `join`/`spectate` or `host_auth` before `spectate` → `invalid_state`; participant
  messages from others → `not_joined`; host messages from non-hosts → `forbidden`; kicking an unknown/kicked
  seat → `bad_request`; `start_now`/`end_now` in the wrong phase → `invalid_state`.
- `counts` to spectators are coalesced to ≤ 1/s (timer); after a kick they are sent at once.
- HTTP errors are `{error, code}`; the origin `403` and `405` stay plain text like the other routes.

### Limits (§13–§15)
- Create order: TOTP secret parses (else `500 server_misconfigured`) → per-IP create limit (no seeds only) →
  body/fields/starter (`400`) → with seeds: IP lockout (`429 rate_limited`), missing `totp` → `403 totp_required`
  (not counted as a failure), wrong or non-6-digit → `403 totp_invalid` (counted) → without seeds: quota
  (`429 quota_exceeded`) → DO (`409 exists`). A `409` doesn't release the existing competition's reservation.
- The WS per-IP limit rejects the upgrade with HTTP `429` (the browser just sees a failed connection, not 4029),
  so WP-B should back off on failed connects too, not only on close 4029.
- Per-socket budgets count every frame that reaches the DO (pending cap: the 4th frame while pending closes
  4029; the 6th `join`/`host_auth` closes 4029). A client that answers `name_required` more than twice on one
  socket will hit the pending cap — reconnect for further attempts.
- Purge: `endAt + 2 h` until the first seat is taken, then `endAt + 7 d`; `start_now`/`end_now` recompute it and
  update the quota's `end_at` (frees an active slot).

### Tests / verification
- `npm run test:unit`: 46 tests pass (payload codec + shared fixtures, competition logic, TOTP RFC 4226/6238
  vectors, CORS). `npm run test:competition`: 129 checks pass against local `wrangler dev` (main suite, quota
  caps, TOTP gate, malformed secret). `npm run typecheck` clean.
- `scripts/test-phase2.ts` (pre-existing) already failed on the base commit: its CORS step uses
  `Origin: http://localhost:5173`, which the default allowlist no longer contains. Unchanged; it runs last in
  `npm test`.
- Not verified: production Workers Rate Limiting (only the local simulation), DO eviction/hibernation wakes
  (wrangler dev doesn't evict; reconstruction is code-reviewed only), the 3 s alarm flush while sockets stay open
  (flush-on-close and persistence are tested), and the actual purge (hours away).

## WP-B deviations / notes (continued): client (§2, §6, §12–§14)
- Elm event constructors are `WelcomeEvent`, `JoinedEvent`, `CountsEvent`, `ErrorEvent` (the plain names are
  the payload type aliases); `Seat`, `SeatRemoved`, `Resync`, `SettingsChanged`, `HostOk`, `Status`, `Created`,
  `CreateFailed`, `Unknown` as planned. Main-level competition tests live in `tests/CompetitionTest.elm`
  (not `PlayTest.elm`); `NewCompetition` is `ShareModal.ResetGame`; `GridResized` reuses the existing
  `WindowResized` (onResize + initial `getViewport`).
- Flags: `competition = {roomId, role: "participant"|"spectator"}`; a host is a spectator whose stored key
  `competition.js` sends as `host_auth`; Elm switches to host controls only on `host_ok`.
- No ack exists for an accepted `model`, so "a thumbnail once after the first accepted model" is: the first
  thumbnail goes 1.5 s after the first sent model unless `rejected_build` arrived (which cancels it).
  `throttled` does not say which frame it throttled; the client retries the type of the last frame it sent.
- Close 4001 (replaced by another tab of the same seat) and 1001 (purged) stop reconnecting, like 4003/4004/
  4008, so two tabs never fight over a seat; the participant sees "Open in another window".
- A `joined` for the seat this page already had (a reconnect) keeps the local board, which is newer than the
  server's, and sends it again instead of resetting to `joined.model`.
- `error ended` while seated only stops sending; before a seat it stops re-joining (overlay "has ended").
- Names: at most 24 **UTF-16 code units**, never splitting a character (conservative if the server counts code
  units or code points).
- `fitGrid` keeps the column count non-decreasing as cards are added (the max of the per-count optimum), which
  still fits because more columns means fewer rows.
- Presentation Esc: browsers use Esc to leave fullscreen and may not deliver it to the page; the header's exit
  button always works, and the presentation layout fills the window even without fullscreen.
- §13/§14: the organizer-code field was never built; the 6-digit verification code (`totp`) is sent only when
  complete, never stored, cleared after `totp_invalid` and after success. `rate_limited` / `quota_exceeded` show
  "Liian monta kisaa juuri nyt, yritä myöhemmin" / "Too many competitions right now, try again later".
- After WP-A's notes: the client also backs off ≥ 10 s + jitter after 3 connections in a row that never got a
  `welcome` (a 429-refused upgrade looks like a failed connect); a `welcome` resets it. At most two `join`s go
  out on one socket (welcome + one name answer); a further name answer reconnects and joins on the fresh
  socket, so the 3-frame pending cap is never hit. `bad_starter` and `server_misconfigured` have localized
  messages in the share dialog.
