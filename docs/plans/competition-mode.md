# Plan: authoritative Competition mode ("Kisa")

Status: plan for branch `claude/share-game` (brick-play PR #2) + new Durable Objects in
`notes/signaling`. Two work packages run in parallel against the protocol in §3 and the payload
spec in §4: **WP-A** (notes/signaling, implemented on `claude/competition-room`) and **WP-B**
(brick-play). §10 is the sequenced integration.

**Revision 2 (plan review).** The addenda (§12–§15) and both "deviations / notes" sections are folded
into §1–§11; the implemented WP-A behaviour is the baseline. Items marked **⚑ CR-n** describe the
intended behaviour where the current code is wrong. They are code-review findings (see
`competition-mode-review.md`), not silent spec changes. Items marked **(rev. 2)** are spec changes for
WP-B, which is still implementing. §16 lists every change and its impact.

## 1. Decisions

| # | Decision | Rationale |
|---|----------|-----------|
| D1 | New SQLite-backed DO class `CompetitionRoom` (binding `COMPETITIONS`), one per competition, `idFromName(ROOM.toUpperCase())` in its own namespace, plus the singleton `CompetitionQuota` (binding `COMPETITION_QUOTA`, §13). Both are in migration tag `v3`. | Server-authoritative seats, clock, starter kit and final builds that survive host reloads; no clash with WebRTC `Room` ids. |
| D2 | Participants and spectators use **plain WebSocket** (hibernation API); no WebRTC for competitions. | Spectators see everyone at any time, any number of them, no single-broadcaster limit, no TURN. |
| D3 | Created explicitly by `POST /competition/create` from the share dialog ("Luo kisa"). Settings **and the starting payload (board + kit)** live on the server; links carry no settings and no payload. Settings change only via host `start_now` / `end_now`. | No hijack (409 on existing id); editing a URL cannot change kit or time. |
| D4 | **Host key**: 32-char base64url random made in the browser, stored as SHA-256 hex. Sent only in a WS message (`host_auth`), never in a query string. | Spectator link is safe to project; host actions need the key. |
| D5 | **Seat token**: 32-char base64url per device per room in localStorage `brickplay.game.<ROOM>.token`, stored as SHA-256 hex. Returning token reclaims its seat; disconnects never free seats; only host `kick` does. A kicked token can never rejoin. The client deletes it on `kicked`, so a reload asks for a new seat (kick = "free this seat", not a ban). | "When it is full, it is full." |
| D6 | **Server time is the only clock.** DO silently ignores `model`/`thumb` before `startAt`, rejects them when `now > endAt + GRACE_MS` (5000), and rejects new seats when `now > endAt`. `welcome`/`joined`/`settings` carry `now`; client offset = `now - Date.now()`. | "When time is up, time is up." |
| D7 | **Kit enforcement is server-side.** The DO decodes the starter at create and every submitted build (TS port of `Studio.HashPayload` decoding, §4). It rejects set-mode builds that exceed the kit or alter the glued base (`error rejected_build` + `resync`). Server computes `bricks` itself. Free competitions: well-formedness + size only. Shared fixtures keep the Elm and TS codecs in lockstep. **(rev. 2)** The client must not produce a rejectable build through normal UI (§6.3 "set-competition editing"). | Participants cannot widen their kit by editing URLs or messages, and honest participants never see a resync. |
| D8 | Builds kept: last **accepted** model + thumbnail per seat in SQLite until purge at `endAt + 7 d` (`endAt + 2 h` while no seat was ever taken). | Final builds frozen and kept. |
| D9 | Traffic: model ≤ 1 / 3 s per participant (client throttle; server floor 2 s); thumbnail ≤ 1 / 15 s, only after a model change, never on camera moves; base64 instead of JSON int arrays; thumbnails 256 px WebP q0.5. **(rev. 2)** Fall back to JPEG q0.6 when the browser can't encode WebP (Safari/iOS returns PNG, which the server refuses). | Free plan budget (§8). |
| D10 | Max participants 1–50; spectators ≤ 200 per room. | Initial sync size, fan-out CPU. |
| D11 | Remove the PR #2 game additions from `share.js` (`maxViewers`, `welcome`, `rejected`, `acceptedCount`, `room_full`, `Viewer.onControl`, `'game'` msg), main.js (settings segment in `#/game`/`#/grid` regexes, game branches) and Ports (`gameClockOffset`), plus their tests. Rinnakkaisleikki (`#/play` + `#/grid`) and live crafting (`#/watch`) stay as on `main`. | Dead once competitions don't use WebRTC. |
| D12 | Names: prompt on competition participant links when none is stored (`brickplay.playerName`, global). Server: control/format characters (Unicode Cc/Cf) stripped, trimmed, truncated to 24 code points; empty → `name_required` (join) / `bad_request` (rename). Client: ≤ 24 UTF-16 code units, never splitting a character. Duplicates allowed (seat number disambiguates). Also seed `participantName` for `#/play` participants from it (no prompt). See review open question Q4 (shared tablets). | Fixes "everyone is Rakentaja". |

## 2. URLs (brick-play hash routes)

PR #2's `#/game/ROOM/MAX.START.MIN/b/...` and `#/grid/ROOM/MAX.START.MIN` are dropped (unreleased).

| Who | Hash | Notes |
|-----|------|-------|
| Participant | `#/game/ROOM` | Board + kit come from the server (`welcome.starter`, then `joined.model`). Any trailing `/b/...` is **ignored**. The hash is not rewritten with the build (server holds it). |
| Spectator | `#/game/ROOM/watch` | Read-only grid. **Never** authenticates as host, not even in the browser that created the competition and holds the key (S2-3 fix). Safe to project. |
| Host | `#/game/ROOM/host/HOSTKEY` | JS stores the key in localStorage (`brickplay.game.<ROOM>.host`), then `replaceState`s to `#/game/ROOM/host` (key out of the address bar). |
| Host (stored key) | `#/game/ROOM/host` | Authenticates with the key stored on this device (the creating browser, or one that opened the host link). Without a stored key: the spectator grid plus a "host key missing on this device — open the host link from the share dialog" notice. The share dialog's "Open host view" button opens this keyless form. |

`ROOM`: 7 chars from `ABCDEFGHJKLMNPQRSTUVWXYZ23456789` (existing generator); server accepts `^[A-Za-z0-9]{4,16}$`, uppercased, `CREATE` reserved.
Route regex (`competitionRoute` in `competition.js`, used by main.js): `^#\/game\/([A-Za-z0-9]{4,16})(?:\/(watch|host)(?:\/([A-Za-z0-9_-]{22,64}))?)?(?:\/.*)?$` (no 2nd group → participant; a key after `watch` is ignored). Elm gets `competition.role` = `participant` / `spectator` / `host` / `hostMissing`.

## 3. Wire protocol (normative)

Base `VITE_SIGNALING_URL` (default `https://broadcast-signaling.palikkaharrastajat.workers.dev`). Origins are checked with the existing `isAllowedOrigin` on create and on the WS upgrade; rakenna is already allowed. Origin checks are anti-embedding hygiene, not authentication.
"Payload" below = **uncompressed** `BF` v1 bytes (what `HashPayload.encodeBytes` / `Link.*Hash` return; *not* the deflated URL form), base64 **standard** alphabet with padding.
Per-IP key for every limiter (§13/§14): `CF-Connecting-IP`, else `"unknown"`. **⚑ CR-5:** truncate IPv6 addresses to their /64 prefix (one host controls a whole /64).

### 3.1 `POST /competition/create`
```json
{ "roomId": "K7P2X4Q", "hostKey": "<32 base64url>",
  "settings": { "maxParticipants": 20, "startAt": 1766152800000, "buildMinutes": 15 },
  "starter": "<payload base64, ≤ 40000 chars>",
  "totp": "123456" }
```
Order of checks (Worker, as implemented):
1. Origin (plain-text 403).
2. TOTP secret parses (else `500 server_misconfigured`).
3. Per-IP create limiter, only when no seeds are configured (§15; see open question Q2) → `429 rate_limited`.
4. Body ≤ 48 KB, JSON, `validateCreate` → `400 bad_request|bad_starter`.
5. With seeds: IP lockout → `429 rate_limited`; missing `totp` → `403 totp_required` (not counted as a failure); wrong or not 6 digits → `403 totp_invalid` (counted).
6. Without seeds: global quota → `429 quota_exceeded`.
7. DO → `409 exists` (a 409 doesn't release the existing reservation).

`validateCreate` checks:
- `roomId` as §2; `hostKey` matches `^[A-Za-z0-9_-]{22,64}$`.
- `maxParticipants` int 1–50; `buildMinutes` int 1–240.
- `startAt` int with `now − 60 s ≤ startAt ≤ now + 7 d`. The client sends `max(start, Date.now())`. **⚑ CR-6:** a host device whose clock is more than 60 s slow gets `400` for "start now". Accept `now − 15 min` and store `max(startAt, now)`.
- `endAt = startAt + buildMinutes·60000`.

Starter rules (§4):
- It must decode. Mode Free → `kind:"free"`; mode Puzzle **with** a kit block → `kind:"set"`; otherwise `400 bad_starter`.
- A set starter is also `bad_starter` when it has a **glued** yaw (rotation mode 1) placement, or when `validateBuild(starter, starter, "set")` fails.
- **⚑ CR-7:** also refuse an empty kit (no entries, or all counts 0) and any count of 0. `Link.fixedModelHash` produces `Just []`, which brick-play opens as a fully glued fixed model, so nobody could build anything. The Elm encoder clamps counts to 1–255, so a 0 count is resubmitted as 1 → `kit_changed`. Today 0-count entries "count as absent".

Responses (CORS as `/collab/create`; JSON errors are `{"error","code"}`):

| Status | Codes / body |
|--------|--------------|
| `201` | `{"ok":true,"roomId","kind","settings":{maxParticipants,startAt,endAt,buildMinutes},"now"}` |
| `400` | `bad_request`, `bad_starter` |
| `403` | origin (plain text), `totp_required`, `totp_invalid` |
| `405` | plain text |
| `409` | `exists` (client retries with a fresh id, ≤ 3) |
| `429` | `rate_limited`, `quota_exceeded` |
| `500` | `server_misconfigured` |

### 3.2 WebSocket `GET /competition/:roomId`
No query params. The Worker checks the origin, then applies the per-IP WS limiter (§13). Over the limit it answers **plain HTTP 429** before reaching the DO; the browser only sees a failed connect, so clients back off on repeated failed connects. Otherwise the DO always accepts the upgrade (browsers can't read handshake status).
- Unknown room → `error not_found` + close 4004, **no storage writes**. The constructor only reads `sqlite_master`; tables are created by the create path.
- Keep-alive: client text `ping` every 25 s → `pong` via `setWebSocketAutoResponse` (doesn't wake the DO, not billed).
- Sockets start `pending`. JSON text frames ≤ **64 KiB** (else `error too_large`); binary frames are ignored.

**Client → server**

| type | fields | from | effect |
|------|--------|------|--------|
| `join` | `token`, `name?` | pending | In order: token of a **kicked** seat → `error kicked` + 4003; token of a live seat → resume (name ignored; older sockets of that seat closed **4001**); unknown token: `now > endAt` → `ended`; no/empty name → `name_required` (stay pending); non-kicked seats ≥ max → `full`; else create a seat (`bricks = bricksOf(starter)`). Reply `joined`. |
| `spectate` | — | pending | Spectators ≥ 200 → `error full_spectators` + 4008. Reply: one `seat` (full form) per non-kicked seat, then `counts`. |
| `host_auth` | `hostKey` | spectator | Constant-time compare of SHA-256 hex → `host_ok`, else `forbidden`. (Host must `spectate` first, so a room at the 200-spectator cap locks the host out. Accepted; D10.) |
| `model` | `b` (payload base64, ≤ 40000 chars), `seq?` | participant | Before `startAt` → `error not_started{retryInMs: startAt−now}`. `now > endAt+5000` → `ended`. Less than 2000 ms since the **seat's** last accepted model → `throttled{retryInMs}`. Identical to the stored model → `accepted` (no write, no fan-out). Decode/validate (§4) fails → `error rejected_build`, then `resync`. Otherwise: store, reply `accepted{modelAt,bricks}`, fan out `seat` with `model` + server-computed `bricks`. |
| `thumb` | `t` (`data:image/(webp|jpeg);base64,…` ≤ 60000 chars), `seq?` | participant | Same start/end rules (`not_started`, `ended`); floor 10000 ms per seat; store + fan out `seat` with `thumb`. Ignored (no reply) if the seat has no accepted model yet. No `accepted`. |
| `rename` | `name` | participant | Only while `now ≤ endAt` (else `ended`); empty after sanitizing → `bad_request`; fan out `seat`. |
| `kick` | `seat` | host | Any time; unknown/already kicked → `bad_request`. Mark kicked, send `error kicked` + close 4003 to its sockets, fan out `seat_removed` + `counts` (immediately). Frees capacity; the token can't rejoin. |
| `start_now` | — | host | Waiting only (else `invalid_state`): `startAt=now`, `endAt=now+buildMinutes·60000`; `settings` to all; purge time and quota `end_at` recomputed. |
| `end_now` | — | host | Building only (else `invalid_state`): `endAt=now`; `settings` to all; purge time and quota `end_at` recomputed. |

**Sequence numbers.** `model` and `thumb` carry `seq`, a per-socket increasing integer chosen by the client (non-negative safe integer; anything else counts as absent). Every reply to such a frame echoes it: `accepted`, and every `error` for that frame (`not_started`, `throttled`, `ended`, `rejected_build`, `too_large`, `bad_request`, `not_joined`, `kicked`). Errors for these frames also carry `frame: "model"|"thumb"`, so `throttled` names the kind to retry. A frame > 64 KiB isn't parsed; its `type`/`seq` are found by a plain scan when present. Frames without `seq` get replies without `seq` (older clients), and the client falls back to matching replies in order.

Client bookkeeping (`competition.js`):
- In-flight models are a map `seq → payload`. **Saved** = every sent model is resolved by `accepted` and nothing newer is waiting.
- `not_started`: the model stays pending and is sent again after `retryInMs` (+ 100 ms, at most 60 s), or at once on the next `settings` (start_now). Same for a thumbnail. This replaces the old silent ignore, which left the save state stuck at "Saving…" when the client's clock said Building a moment before the server's.
- `throttled`: retries only the frame kind named (`frame`; older servers: the last frame sent).
- `rejected_build`: resolves that seq as not saved; `resync` as before. Other errors for a model (`too_large`, …) resolve it as not saved.

Wrong role for a message:
- Second `join`/`spectate`, or `host_auth` before `spectate` → `invalid_state`.
- Participant messages from others → `not_joined`.
- Host messages from non-hosts → `forbidden`.

**Server → client**

| type | fields | to |
|------|--------|----|
| `welcome` | `roomId`, `now`, `kind` (`free`/`set`), `settings{maxParticipants,startAt,endAt,buildMinutes}`, `seatsTaken`, `starter` (payload base64) | first frame to every accepted socket |
| `joined` | `seat`, `name`, `resumed`, `now`, `settings`, `model?` (last accepted payload; absent → use starter), `bricks`, `modelAt?` | participant |
| `resync` | `model` (last accepted payload, or the starter if none), `modelAt?` | participant, right after `rejected_build` |
| `settings` | `now`, `settings` | all, after start_now/end_now |
| `seat` | `seat`, `name`, `online`, `bricks`, `modelAt?`, `model?`, `thumbAt?`, `thumb?` | spectators. Full on spectate; partial afterwards (`seat,name,online,bricks` always; `model`/`thumb` only when changed). Online flips send partial. |
| `seat_removed` | `seat` | spectators |
| `counts` | `seatsTaken`, `maxParticipants`, `online`, `spectators` | spectators, on change (coalesced ≤ 1/s; immediate after a kick) |
| `host_ok` | — | host |
| `accepted` | `seq?`, `modelAt`, `bricks` | participant, for every accepted model (also an unchanged one) |
| `error` | `code`, `message?`, `retryInMs?`, `reason?`, `detail?`, `frame?`, `seq?` | any |

WS error codes: `bad_request`, `too_large`, `not_found`, `full`, `full_spectators`, `ended`, `name_required`, `kicked`, `throttled`, `forbidden`, `not_joined`, `invalid_state`, `rejected_build`, `rate_limited`, `not_started`. HTTP-only codes are listed in §3.1.
`rejected_build.reason` ∈ `malformed`, `too_many_parts`, `mode_changed`, `kit_changed`, `submodels_changed`, `glued_changed`, `not_in_kit`, `kit_exceeded`.
`detail`: `{part,color,allowed,used}` for kit errors; `{part,color,x,y,z}` for glued errors; `{part}` for a loose reference.

Close codes and the client reaction (as implemented):

| code | meaning | client |
|------|---------|--------|
| 4001 | replaced: the same seat joined from another socket (second tab/device) | stop; "Open in another window" overlay |
| 4003 | kicked | stop; delete token |
| 4004 | not found | stop |
| 4008 | spectator cap | stop |
| 4029 | per-socket rate limit (§13) | reconnect after ≥ 10 s + jitter |
| 1001 | purged | stop |
| network error / HTTP 429 | — | backoff 1 → 15 s with jitter; ≥ 10 s + jitter after 3 connects in a row without `welcome` |

`full`/`ended` on join leave the socket open; the client stops re-joining.

Socket attachment (`serializeAttachment`, well under the 2 KB limit): `{ role, seat?, host?, lastModelAt?, lastThumbAt?, …budget counters }`. Throttle floors are checked against the seat's `modelAt`/`thumbAt` (per seat, so reconnecting doesn't reset them).

## 4. Payload decoding & kit validation (both WPs)

Source of truth: `vendor/brick-studio/packages/brick-frame-studio/src/Studio/HashPayload.elm` (encoder/decoder) and `src/Link.elm`. Verified byte for byte (review §A, WP-A notes).

### 4.1 Format the TS decoder must read (`decodePayload(bytes) → Decoded | {error}`)
1. `0x42 0x46`, version `0x01`, flags u8: bit0 mode (1 Puzzle), bit1 kit, bit2 glued, bit3 submodels; other bits must be 0.
2. Part dict: u8 n, n × (u8 byteLen, **UTF-8** string; invalid UTF-8 → malformed), then apply `ensureDat` (append `.dat` unless the name ends `.dat/.ldr/.mpd`, case-insensitive). Submodel references are part-dict entries, so names may be non-ASCII. Colour dict: u8 n, n × u16LE.
3. If glued flag: u16LE count + placements. Then u16LE loose count + placements (main model).
4. Placement: u8 partIdx, u8 colorIdx, rotation, then 3 × varint **deltas** of x,y,z (LEB128 unsigned → zigzag). Deltas accumulate from (0,0,0) and reset at the start of every placement list.
   - Rotation flag byte: `mode = b >> 6`.
   - Mode 0: orthogonal index `b & 0x1F` (0–23).
   - Mode 1: + u16LE yaw (centi-degrees).
   - Mode 2: + 3 × i16LE quaternion (x,y,z; w ≥ 0 implied).
   - Mode 3: malformed.
   - Varints accumulate by multiplication, never `<<` (JS and Elm bitwise ops are 32-bit).
5. If Puzzle **and** kit flag: u8 n, n × (u8 partIdx, u8 colorIdx, u8 count).
6. If submodels flag: u8 n, n × (u8 byteLen + UTF-8 name, u16LE glued count + placements, u16LE loose count + placements).

TS is **stricter** than Elm (Elm decodes index 24–31 as identity and mode 3 as a quaternion; the Elm encoder never produces any of these). The TS decoder returns `malformed` for:
- an out-of-range dict index (placements or kit);
- trailing bytes, or truncated input;
- a varint longer than 5 bytes;
- |absolute coord| > 2^24;
- rotation mode 3, an index > 23, bit 5 set in modes 0/1, or non-zero low bits in mode 2;
- a kit flag without Puzzle mode, or invalid UTF-8.

More than 3000 placements in total → `too_many_parts`. (The 40000-char base64 cap usually binds first.)

`Decoded = { mode, parts, colors, main:{glued,loose}, kit: {part,color,count}[] | null, submodels:{name,glued,loose}[] }`, placement = `{ part, color, rot:{mode,base,yaw?,q?}, x,y,z }`.

### 4.2 Rules (`validateBuild(starter, build, kind)`)
Keys: `part.toLowerCase() + ":" + color`. A placement is a *submodel reference* when `normaliseName(part)` equals `normaliseName(name)` or `normaliseName(ensureDat(name))` of a submodel in the same payload. `normaliseName` is a port of `LDraw.Parser.normaliseName`, the function behind `Document.submodelByName`. Blank part names are never references.
- **Always**: decodes; `bricks` = count of non-reference placements (glued + loose) in main + submodels (server value).
- **kind `free`**: nothing else.
- **kind `set`**, checked in this order (first failure wins):
  1. `mode` Puzzle with a kit block, else `mode_changed`.
  2. Kit multiset equals the starter kit (counts summed per key; 0-count entries count as absent), else `kit_changed`.
  3. The submodel name set (normalised) equals the starter's, else `submodels_changed`.
  4. No **loose** submodel reference anywhere (main or submodels), else `submodels_changed`.
  5. The glued base is unchanged, else `glued_changed`. For main and each starter submodel, the multiset of glued placements must equal the starter's. Comparison: part key, absolute x,y,z and rotation mode + base must be exact; yaw/quaternion components may differ by ±2 (re-encode rounding).
  6. Loose non-reference placements (main + all submodels) are counted per key. A key absent from the kit → `not_in_kit`; a count above the kit count → `kit_exceeded`. Glued parts never draw from the kit (matches `remainingForItem`).

A PartialSet starter may already contain loose parts; they count against the kit like any other. Rules 3 and 4 mean every loose leaf appears exactly once in the built model, so counting payload placements equals counting bricks.
Why glued yaw is refused at create: `HashPayload.encode` never writes yaw. A client therefore re-encodes a glued yaw placement as a quaternion, and rule 5 would reject every build. (Fixture case `yaw-glued-rejects-reencoded` pins the rule-level behaviour.)

### 4.3 Shared test vectors
Canonical file `brick-play/tests/fixtures/competition-payloads.json`, byte-identical copy at `notes/signaling/scripts/fixtures/competition-payloads.json`. The entry format is documented in "WP-B deviations / notes" below.
```json
{ "version": 1,
  "payloads": [ { "name": "set-base", "b64": "...", "raw": false, "decoded": { "mode": "puzzle", "kit": [...], "glued": [...], "looseCounts": {"3001.dat:4": 1}, "submodels": [], "bricks": 5 } } ],
  "cases": [ { "name": "set-exceeds-kit", "kind": "set", "starter": "set-base", "build": "set-one-too-many", "expect": "kit_exceeded" } ] }
```
Required payloads are delivered: 36 payloads, 40 cases and 13 starter verdicts, all checked in Elm, in the JS
reference and in TS. The rev. 2 additions are delivered:
- `submodel-non-ascii`: a glued reference to `"Talo ä.ldr"` (UTF-8 on the wire; Elm lower-cases the reference
  part to `"talo ä.ldr"`, the submodel name keeps its case); case `submodel-non-ascii-accepts-own-starter`.
- `set-grouped-partial-board` (a PartialSet whose loose parts were grouped: a loose submodel reference) and
  `set-grouped-partial-starter` (the same board after `ShareModal.gameStarterDocument`, no submodel left), with
  cases showing the board rejects itself (`submodels_changed`) and the prepared starter accepts itself and
  `set-within-kit`.
- `set-empty-kit` (Puzzle with `Just []`) and the raw `set-zero-count` (set-base with its last kit count 0).
- Top-level **`starters`** list: `[{ "name", "payload", "expect": "ok" | "bad_starter" }]`, the create-time
  verdict (§3.1) for a payload used as a starter. `bad_starter`: malformed, a puzzle without a kit block, an
  empty kit or any 0 count, a glued yaw placement, or a starter that fails its own §4.2 validation. 13 entries;
  the generated Elm module ignores this key.

Test harnesses:
- **Elm** (`tests/CompetitionPayloadTest.elm`): re-builds every non-raw payload, asserts exact bytes and decoded summaries. `scripts/gen-competition-fixtures.mjs` → `tests/CompetitionFixtures.elm`; `make check-fixtures` (in `make check`) fails if it is stale.
- **TS** (`scripts/test-brick-payload.ts`): decode every payload → match `decoded`; run every case → match `expect`; assert byte-equality with `../../brick-play/tests/fixtures/competition-payloads.json` when present.

## 5. WP-A — notes/signaling (implemented)

- `src/brick-payload.ts` (pure): `decodePayload`, `validateBuild`, `kitKey`, `normaliseName`, `ensureDat`, `bricksOf`, base64 helpers (§4).
- `src/competition-logic.ts` (pure):
  - Constants: `MAX_PARTICIPANTS=50`, `MAX_SPECTATORS=200`, `MAX_FRAME=65536`, `MAX_MODEL_B64=40000`, `MAX_THUMB=60000`, `MODEL_FLOOR_MS=2000`, `THUMB_FLOOR_MS=10000`, `GRACE_MS=5000`, `PURGE_AFTER_MS=7d`, empty purge 2 h, `FLUSH_DELAY_MS=3000`, `START_FUTURE_MAX_MS=7d`.
  - Functions: `validateCreate(body, now)`, `sanitizeName`, `phaseAt`, `parseClientMessage`, `checkThrottle`, `nextAlarm`, token bucket, quota decision.
- `src/competition-room.ts`: `CompetitionRoom extends DurableObject<Env>`:
  - **constructor**: ping/pong auto-response. If the `meta` table exists, load meta, seats and the decoded starter into memory. No writes.
  - **`fetch`**: POST → create (schema; 409 if `host_key_hash` exists; set the purge alarm). GET+Upgrade → accept, then `welcome` or `not_found`.
  - **message/close/error handlers** per §3. The `model` path is: phase → end → throttle → equality → `decodePayload` → `validateBuild` → store and fan out, or `rejected_build` + `resync`.
  - **Write coalescing**: accepted model/thumb go to an in-memory dirty map and fan out immediately. A flush runs one `UPDATE` per dirty seat, with bound parameters. Flushes are driven by a storage alarm at `now + FLUSH_DELAY_MS` (3 s, well below the ~10 s hibernation idle time), plus synchronous flushes on `end_now` and participant close.
  - **`alarm()`**: flush. If `now ≥ purge_at`: close everything with 1001 `purged`, `deleteAlarm()`, `deleteAll()`. Otherwise re-arm at `min(flush, endAt+GRACE if future, purge_at)`.
  - **Optional improvement (§8)**: flush on an in-memory `setTimeout` of ~10 s instead. A pending timer keeps the object from hibernating, and every `setAlarm` is a billed row write.
- `src/competition-quota.ts`: `CompetitionQuota` (§13–§15). **⚑ CR-1** (major): the TOTP lockout is not atomic and writes SQLite rows (§14).
- `src/totp.ts`, `scripts/totp-new.ts` (§14).
- `src/index.ts`: classes, bindings, routes `POST /competition/create` (§3.1 order) before `GET /competition/:id`.
- `wrangler.toml`: `COMPETITIONS`, `COMPETITION_QUOTA`, `[[ratelimits]]` `COMPETITION_CREATE_LIMITER` (5/60), `COMPETITION_WS_LIMITER` (30/60), `[[migrations]] tag="v3" new_sqlite_classes=["CompetitionRoom","CompetitionQuota"]`.
- `package.json`: `test` = unit (`test-cors`, `test-brick-payload`, `test-competition-logic`, `test-totp`) + `test-competition.ts` + `test-phase2.ts`.
  - **⚑ CR-8:** `test-phase2.ts` fails before this work (its CORS step uses `Origin: http://localhost:5173`, no longer a default). Fix the harness, e.g. spawn `wrangler dev` with `--var ALLOWED_ORIGINS:"http://localhost:5173 …"`, so that §7.12 can pass.
- `README.md`: competition section, TOTP enrollment/rotation/revocation, fixed default-origins list (local dev: `--var ALLOWED_ORIGINS:"http://localhost:5175 http://127.0.0.1:5175"`).

### 5.1 Storage schema
```sql
CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
-- room_id, host_key_hash, kind, starter (base64), max_participants, build_minutes,
-- start_at, end_at, created_at, purge_at, created_by (TOTP label, optional)
CREATE TABLE IF NOT EXISTS seats (
  seat INTEGER PRIMARY KEY,        -- 1-based, never reused (max+1, kicked included)
  token_hash TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL, joined_at INTEGER NOT NULL, kicked INTEGER NOT NULL DEFAULT 0,
  bricks INTEGER NOT NULL DEFAULT 0,
  model TEXT, model_at INTEGER,    -- last ACCEPTED payload base64 (≤ 40 KB)
  thumb TEXT, thumb_at INTEGER     -- ≤ 60 KB; rows stay far below the 2 MB row limit
);
```
Values are always bound parameters, because SQL statement text is capped at 100 KB. The tables are created only by the create path.

### 5.2 WP-A tests (implemented: 46 unit tests, 129 integration checks)
Unit tests cover:
- validateCreate bounds, sanitizeName, parseClientMessage, phaseAt, throttle, nextAlarm, buckets, quota.
- TOTP RFC 4226/6238 vectors.
- The payload codec and the shared fixtures.

Integration (`test-competition.ts` against `wrangler dev`) covers:
- create 201/409/400/403; unknown room 4004; name_required → join → resume + 4001.
- `full` persistence; late spectator full sync; throttle; host auth/kick/forbidden.
- `end_now` + grace; persistence after close; set/free validation + resync; too_large; quota caps; TOTP gate; malformed secret.

**To add with the CR fixes:**
- CR-1: a parallel TOTP burst from one IP key verifies at most 5 codes, and a success refunds its attempt.
- CR-5: IPv6 /64 keying.
- CR-6: startAt clamp.
- CR-7: empty-kit and 0-count starters.

## 6. WP-B — brick-play

### 6.1 JS
- `competition.js` (injectable `WebSocket`, timers, `now`, `storage`, `fetch`):
  `CompetitionClient({ signalingUrl, roomId, role: 'participant'|'spectator', hostKey?, captureThumb?, onEvent })`
  - Reconnect backoff 1 → 15 s with jitter; ping every 25 s; close codes per the §3.2 table; ≥ 10 s + jitter after 3 connects in a row without `welcome`.
  - **Participant:**
    - On every `welcome`, send `join{token,name}`. The token is created once via `crypto.getRandomValues`; the name comes from `brickplay.playerName` if stored.
    - `joined` → store the name; if a pending latest model exists, flush it.
    - `name_required` → emit, wait for `setName(name)`, re-join. At most two `join`s per socket; a further answer reconnects, so the 3-frame pending cap is never hit.
    - `full`/`ended` before a seat → stop re-joining. `ended` while seated → stop sending.
    - `kicked` → delete the token, no reconnect. 4001 → stop, "Open in another window".
  - **`pushModel(bytes, {final})`**:
    - Encode to base64 and keep only the latest.
    - Send on the leading edge, then a trailing send at ≥ 3000 ms; `final` is sent as soon as possible.
    - On `throttled`, resend the frame kind it names after `retryInMs`; on `not_started`, keep the model and resend it after `retryInMs` or on `settings` (§3.2 sequence numbers). Send nothing after `ended`.
    - On `rejected_build`, drop the pending latest (the Elm resync pushes again).
  - **Thumbs** (no ack exists):
    - The first thumbnail goes 1.5 s after the first sent model, unless `rejected_build` arrived.
    - Later ones go when the model changed since the last thumb and ≥ 15 s have passed; one more goes with `final`.
    - `captureThumb` (main.js): 256 px, `toDataURL('image/webp', q)` for q in 0.5, 0.35; skip if still > 60000 chars.
    - **(rev. 2)** If the result doesn't start with `data:image/webp`, use `image/jpeg` (0.6, then 0.4). Safari/iOS returns PNG for WebP, and the server only accepts WebP/JPEG.
  - **Spectator:** on `welcome`, send `spectate`, then `host_auth` if a key is stored. Methods: `kick`, `startNow`, `endNow`.
  - **`onEvent`:** server messages verbatim, except that `starter`/`model` base64 become `bytes` int arrays (`welcome.starterBytes`, `joined.bytes`, `resync.bytes`, `seat.bytes`). It also emits `{type:'status',state}`.
  - Exports `bytesToBase64`, `base64ToBytes` and `createCompetition(signalingUrl, {settings, starterBytes, totp?}, deps)`. The latter generates ids, POSTs, retries 409 up to 3 times, stores the host key, and maps HTTP error codes to `createFailed{error}`.
- `main.js`:
  - `#/game` branch (§2); `#/play`/`#/grid` back to the `main` form; host-key redirect.
  - Flags `playerName` and `competition: {roomId, role}`. A host is a spectator with a stored key; Elm shows host controls only on `host_ok`.
  - Participants boot with an empty locked board (the URL payload is ignored); no `setUrlHash` rewriting for competitions.
- `share.js` + `tests/share.test.mjs`: revert the PR #2 additions (D11).

### 6.2 Ports
Remove `gameClockOffset`.
- Add `competitionCommand : Json.Encode.Value -> Cmd msg`. Commands: `{cmd:"create",settings,starter:[Int],totp?}`, `{cmd:"model",bytes,final}`, `setName`, `rename`, `kick`, `startNow`, `endNow`, `{cmd:"fullscreen",on}`.
- Add `competitionEvent : (Json.Decode.Value -> msg) -> Sub msg`. Events: the §3 server messages with bytes, plus `status`, `created{roomId,hostKey}` and `createFailed{error}`.

### 6.3 Elm
- `BuildGame.elm`:
  - Drop `encode/decode/fromHash`; keep `Settings`, `Phase` and the clocks.
  - Add `Schedule`, `phaseOf`, `Route` + `parseRoute`, `sanitizeName`, `fitGrid`, and the max clamp 1–50.
  - `fitGrid {count,width,height,aspect,labelPx,gap} → {cols,cardWidth}`; the column count never decreases as cards are added.
  - Add `Event` + `eventDecoder`. Constructors: `WelcomeEvent`, `JoinedEvent`, `Resync`, `SettingsChanged`, `Seat` (partial fields as `Maybe`), `SeatRemoved`, `CountsEvent`, `HostOk`, `ErrorEvent{code,reason,retryInMs}`, `Status`, `Created`, `CreateFailed`, `Unknown`.
- `Competition.elm` holds the client state; `tests/CompetitionTest.elm` holds the Main-level tests.
- `Main.elm`:
  - **State:** `competition : Maybe Competition` replaces `game`/`gameClockOffset`.
    - Status values: `Connecting|NeedName|Seated|Full|Ended|Kicked|NotFound|Replaced`.
    - `SeatView = { seat, name, online, bricks, bytes, thumbnail, modelAt }`.
    - Competitions don't set `reverseParticipantRoom`/`reverseHostRoom`.
  - **Applying payloads:** `applyPayload` is factored from `init` (document, `free`, `inventory` = full kit, glue editable only if free). It is used on:
    - `Welcome` (the starter, before the participant is seated);
    - the **first** `Joined` of the page (`bytes` if present, else the starter);
    - `Resync`, with the toast "Rakennelma palautettiin viimeisimpään hyväksyttyyn versioon" / "Your build was restored to the last accepted version".
  - **Reconnects:** a later `Joined` for the same seat keeps the local board (newer than the server's) and pushes it again.
  - **Locking:** `gameLocked` locks the participant unless they are `Seated` and `phaseOf (nowMillis + clockOffset)` is `Building`.
    - Keep the `updateApp` guard and the end-transition tick (`final=True` push, clear selection).
    - The counted dock stays the client-side kit lock.
  - **Pushing:** push `{cmd:"model", bytes = liveHash}` on document change while seated (not on camera change).
  - **(rev. 2) Set-competition editing** (kind `set`, participant). Disable:
    - Paste (`Core.setPasteEnabled False` in `applyCompetitionBytes`/`applyPayload`) and Duplicate;
    - Group, Ungroup and `ToggleGroupLock` (ring buttons hidden; keyboard and gamepad paths become no-ops);
    - recolouring the selection.

    Each of these is an existing client path to a build that §4.2 rejects:
    - Paste is enabled and unguarded in set mode, so copy+paste exceeds the kit (`Main.elm` `Paste -> runCore Core.pasteClipboard`; `setPasteEnabled (isFree || not (List.isEmpty inventory))`).
    - `Core.groupSelection` creates `submodelN.ldr` plus a loose reference → `submodels_changed`.
    - Grouping a glued part with loose ones makes the client treat them all as glued (`Document.gluedPlacementIds`, `isGluedOrHasGluedMember`): an unlimited dock locally, `glued_changed` on the server.

    Each would loop: reject → resync → the child repeats the action. Optional safety net: move `tests/competition-reference.mjs` into a runtime module and validate in `competition.js` before sending, treating a failure like `rejected_build`.
  - **Views:**
    - Name prompt modal.
    - Overlays: Connecting / Full / Ended / Kicked / NotFound / Replaced / Waiting / Time's up ("Rakennelmasi on tallennettu").
    - Timer pill.
  - **`viewCompetitionGrid`:**
    - Header: online/seats/max, phase pill, host Start now / End now, presentation toggle, copy participant link.
    - Cards by seat: name `#n`, bricks, offline dim, host kick with confirm.
    - Click a card → inspect via `viewInspectedParticipant {name, bytes}`. The card function is shared with the Rinnakkaisleikki grid.
  - **Presentation mode:** dark, big timer (≥ 8vh), `fitGrid` driven by `WindowResized` (onResize + initial `getViewport`), and QR lobby (§12).
    - Fullscreen is requested but not required. Esc may be swallowed by the browser, so the header exit button always works.
  - `#/play`: `participantName` comes from the flags `playerName`.
- `ShareModal.elm`:
  - The Game kind keeps the settings (max 1–50) and the base picker (Free / PartsSet / PartialSet).
  - "Luo kisa / Create competition" → `{cmd:"create", starter = gameStarterPayload build model, totp?}`. `gameStarterPayload` glues every transitively glued placement directly.
  - **(rev. 2)** For set bases it also **explodes loose submodel references** into loose leaf placements, because a PartialSet board can contain grouped loose parts, whose reference fails §4.2 rule 4 on the starter itself. The server refuses such a starter with `bad_starter`.
  - **(rev. 2)** Disable create, with a hint, when a set base would have an empty kit (e.g. PartsSet from a free build whose parts are all glued).
  - After creation the inputs are locked, and the dialog shows:
    - the participant link `#/game/ROOM` (QR + copy);
    - the spectator link and "Open host view";
    - **(rev. 2)** the host link **collapsed by default** behind "Näytä isännän linkki" ("keep secret"). The dialog is often on a projector, and a visible host key lets anyone with a phone camera become host.
  - TOTP field and error messages per §13/§14; `NewCompetition` is `ResetGame`.

### 6.4 WP-B tests
- Fixtures (delivered) + §4.3 additions.
- `BuildGameTest.elm`:
  - `parseRoute`: participant with/without an ignored `/b/...`, watch, host, host without a key → watch, bad ids, `#/play` not matched.
  - `phaseOf` with offsets; `eventDecoder` for every server message; `sanitizeName`.
  - `fitGrid`: 1/12/50 seats at 1920×1080 and 390×844 fit; cols monotone.
- ShareModal:
  - URLs after `GameCreated`; host link collapsed; locked inputs; clamp to 50.
  - The create command carries the prepared starter (no loose references for set bases); an empty-kit base disables create.
- `CompetitionTest.elm`:
  - Participant locked before `Joined`, unlocked while Building, locked + final push after the end.
  - Server kit wins over a URL `/b/`; `Resync` replaces the board; a second `Joined` keeps the board and pushes.
  - Full / Replaced overlays; paste/duplicate/group/recolour disabled in set competitions; partial-seat merge; SeatRemoved.
- `tests/competition.test.mjs`:
  - Joining: join on welcome with stored token + name; token reused across reconnects; `name_required` → `setName`.
  - Model pushes: throttle burst (10 pushes/1 s → leading + trailing latest); final bypass; throttled retry; `rejected_build` drops pending.
  - Thumbnails: thumb timing; JPEG fallback.
  - Stops: no re-join after `full`; `kicked`; 4001/1001 stop; 4029 / failed-connect backoff.
  - Spectator: `spectate` + `host_auth`.
  - Codec and creation: base64 round-trip; bytes conversion; `createCompetition` 409 retry + host key stored + error mapping.
- `make test` green.

## 7. Acceptance criteria
1. Host creates a competition in the share dialog; participant/spectator/host links appear (host link hidden until revealed); an existing id can't be reused (409).
2. Spectators opening `#/game/ROOM/watch` any time see every seated participant (thumbnail, name, server-counted bricks); many spectator tabs work; host reload loses nothing.
3. With max N the (N+1)-th device gets "Kisa on täynnä" even after others disconnect; a returning browser reclaims seat and build; a second tab of the same browser shows "open in another window" instead of fighting over the seat.
4. Building is locked before start and after end by server time; a device clock off by ±10 min still behaves correctly (on the host's device at create only after CR-6). The server rejects updates after `endAt+5 s` and new seats after `endAt`; final builds stay visible 7 days.
5. **Set competitions**:
   - Participants get board + kit from the server; changing the URL has no effect.
   - A build crafted via devtools with an extra/foreign part, a changed kit or a moved/removed glued part is rejected and never shown to spectators. The participant's board resyncs to the last accepted build with a toast.
   - Normal UI use (dock, move, rotate, delete, undo/redo, clear) never triggers a rejection.
   - Free competitions accept any well-formed build within the size limits.
6. Elm and TS agree on every shared fixture; both test suites read the same JSON (byte-identical copies).
7. Name prompted once; grid shows real names.
8. Host can kick (frees seat), start now, end now; spectators without key can't.
9. Presentation mode fits 50 cards on a 1920×1080 screen without scrolling, with a big timer.
10. Camera moves send nothing; ≤ 1 model / 3 s, ≤ 1 thumbnail / 15 s per participant.
11. `#/play`+`#/grid` and `#/watch` behave as on `main`.
12. `npm test` (notes/signaling, incl. `test-phase2.ts` after CR-8) and `devenv shell -- make test` (brick-play) pass.
13. A participant who loses the connection for < 1 min while building loses no edits; an iPad/Safari participant gets a thumbnail.

## 8. Cost / throttling budget (Workers free plan — verify current numbers in the dashboard before an event)
**Free-plan allowances:**
- 100 k DO requests/day: each WS upgrade = 1; incoming WS messages billed 20:1; auto-response pings not billed.
- 100 k SQLite rows written/day and 5 M rows read/day, **shared by every DO on the account** (incl. notes' `Room`/`CollabRoom`).
- 5 GB storage; outgoing WS messages free.
- 10 ms CPU per Worker request: the create path (decode + self-validation + HMAC) fits.

**Incoming messages, worst case** (50 participants × 60 min): ≤ 1200 models + 240 thumbs each → 72 k messages ≈ **3.6 k billed requests**.

**Rows written** (the dominant cost): one `UPDATE` per dirty seat per flush, plus a `setAlarm` per flush cycle (alarms are billed as row writes).
- With the 3 s alarm flush: worst ≈ 50 × 1200 = **60 k rows per hour** of building; realistic (children pause) 10–20 k/h.
- A single long, busy competition can therefore exhaust the account's daily write budget. At that point every DO write on the account fails, notes signaling included.
- Mitigations, in order of cost:
  - a `setTimeout` flush at ~10 s (worst 18 k/h, no alarm writes; §5 optional improvement);
  - capping `buildMinutes` (open question Q3);
  - Workers Paid for event days.

**Other limits:**
- DO duration: an active competition never hibernates (≈ 60 min × 128 MB ≈ 450 GB-s).
- CPU: validating ≤ 3000 placements takes well under a millisecond.
- Storage: ≤ ~5 MB per competition worst case, purged after 7 days (2 h if empty).

## 9. Work split
- **WP-A (notes/signaling)**: §3, §4.1–4.2 in TS, §5, §13–§15. Done; CR-1, CR-5–CR-8 are its follow-ups.
- **WP-B (brick-play)**: §2, §4.3 fixtures, §6, §12–§14 UI parts; the rev. 2 items in §4.3/§6.
- Neither edits the other repo; the fixture JSON is copied by WP-A from brick-play (WP-A never edits the brick-play copy).

## 10. Integration (after both)
1. Copy fixtures, `cmp` both copies, run both suites.
2. Start both servers:
   - `cd notes/signaling && npx wrangler dev --var ALLOWED_ORIGINS:"http://localhost:5175 http://127.0.0.1:5175"`
   - `cd brick-play && VITE_SIGNALING_URL=http://localhost:8787 devenv shell -- make dev WATCH_PORT=5175`
3. Browser smoke test with a set competition (start +1 min, 2 min, max 2):
   - two participants, plus a third that gets `full`;
   - a second tab of one participant (Replaced) and a late spectator;
   - a model crafted via devtools that exceeds the kit → rejected + resync;
   - copy/paste and group are unavailable;
   - Wi-Fi off for 10 s while building → no edits lost;
   - an iPad/Safari participant gets a thumbnail;
   - host kick, `end_now`, and reloading a spectator after the end.
4. Deploy is user-approved, not done by the implementers. Set `COMPETITION_TOTP_SEEDS` first if the gate is wanted (`wrangler secret put`), then run `wrangler deploy` (migration v3) **before** merging PR #2.

## 11. Open questions / risks
User decisions are collected as Q1–Q5 in `competition-mode-review.md`. Risks:
- Free-plan rows written are account-wide (§8). Big or long competitions → Workers Paid, a `setTimeout` flush, or a cap on `buildMinutes`.
- DO eviction (deploy/crash) before a flush loses ≤ 3 s; the client's reconnect rule re-pushes the current build. After the end, the last flush is the `endAt+grace` alarm, plus flushes on `end_now` and participant close.
- Glued rotations: quaternions re-encode to identical bytes (WP-B finding); glued yaw starters are refused at create. Edge case: a glued quaternion within 0.01 of a canonical orientation would re-encode as orthogonal. The Elm encoder never writes one, so only hand-crafted starters are affected.
- Submodels in set competitions are restricted to the starter's glued structure: the client disables grouping (rev. 2), and set starters explode loose groups.
- Anyone on an allowed origin can create competitions unless TOTP is configured; per-IP limits, the global quota (without TOTP) and the purge alarm bound abuse.
- Seats and devices:
  - Two devices → two seats (host can kick).
  - Cleared localStorage loses the seat.
  - Two tabs of one browser → one seat; the older tab stops ("Open in another window"). There is no in-app take-over button; reloading that tab takes the seat back.
  - A kicked device can rejoin as a new seat after a reload (D5).
- Thumbnails are client-rendered and can disagree with the model, or show anything (host can kick); the inspect view renders the accepted model.
- Host link: whoever holds it is host. Removing the key from the address (`/host`) and the collapsed host link limit leaks; project the spectator link, which is never a host screen, even on the creator's device.
- Spectator data:
  - Names (as typed) and builds are visible to anyone with the room id until purge. Room ids are 7 chars ≈ 35 bits, and WS upgrades are limited per IP.
  - Shared tablets reuse the stored name (Q4).
- `online` lags when a phone sleeps without closing its socket (TCP timeout). Optional fix: treat a socket whose last auto-response (`getWebSocketAutoResponseTimestamp`) is older than 60 s as offline.
- A participant who unlocks the UI via devtools can still change the build during the 5 s grace window; accepted.
- There is no ack for accepted models, so "Rakennelmasi on tallennettu" is optimistic (Q5).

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
- Rev. 2 follow-ups for the reference module (test-only): decode names as UTF-8 (now Latin-1 via
  `String.fromCharCode`), match references with `normaliseName`, and use the §4.2 rule order (it checks main
  glued before submodel names; reasons only differ for builds breaking several rules).

### Rotation round trip (§11) — finding
- Orthogonal: exact. Quaternion: `rot-quaternion-glued` (30° Y, 45° about (1,1,1), 17° X, a half turn about a
  tilted axis where `w = 0`, a 200° turn) decodes and re-encodes to **identical bytes** in Elm, so the ±2
  tolerance is comfortably enough for anything brick-play writes.
- Yaw (mode 1): `HashPayload.encode` **never writes yaw**; a decoded yaw placement re-encodes as a quaternion
  (`rot-yaw-reencoded`). Under §4.2 rule 5 (rotation mode exact) that build is `glued_changed`; the case
  `yaw-glued-rejects-reencoded` pins this. Resolved: set starters with glued yaw are refused at create (§3.1).

### Glued submodels (flaw in §4.2 vs. the client) — mitigated in WP-B
- The client treats every member of a glued submodel reference as glued (`Document.isPlacementGlued` is
  transitive; `remainingForItem` and `Link.freeSharePayload`'s kit use it), but `HashPayload.encode` only marks
  **directly** glued placements as glued. A parts set with a glued submodel whose members are not themselves
  glued therefore encodes those members as *loose* submodel placements that are not in the kit, and the
  server would reject the starter's own content (`not_in_kit`).
- Conservative fix on the client (no protocol change): before encoding a competition starter, brick-play
  glues every transitively glued placement directly. The submodel fixture is built that way. Rev. 2 adds:
  explode loose submodel references in set starters, and disable grouping in set competitions (§6.3).

## 13. Addendum: rate limiting (orchestrator, normative; implemented)
WP-A:
- **Edge per-IP limits**:
  - Implemented with the Workers Rate Limiting binding: `[[ratelimits]] name, namespace_id, simple = { limit, period }`. `period` is 10 or 60, and counts are per Cloudflare location and approximate.
  - Key = §3 per-IP key (⚑ CR-5: IPv6 → /64).
  - `POST /competition/create`: 5/60 s, applied only without TOTP seeds (§15; Q2).
  - Competition WS upgrades: 30/60 s. Open question Q1: 120. A classroom of 30–50 devices behind one school NAT, reconnecting after a Wi-Fi blip, starves at 30, because rejected attempts count too.
  - Over the limit → HTTP 429 `{"error","code":"rate_limited"}`. A WS upgrade is rejected with 429 before reaching the DO. Without the binding (local dev/tests), limits are skipped.
- **Global quota DO** `CompetitionQuota`:
  - Singleton `idFromName("global")`, SQLite, migration in the same v3 tag.
  - `reserve` on create allows at most 30 creations per UTC day and at most 10 *active* competitions (created, not yet past `endAt`).
  - Rows are released or expire by `endAt`; `setEnd` runs on start_now/end_now.
  - Over the limit → 429 `quota_exceeded`. Limits are configurable via `COMPETITION_DAILY_CREATES` and `COMPETITION_MAX_ACTIVE`.
  - Applies only without TOTP seeds (§15).
- **Per-socket limits in CompetitionRoom**:
  - Token bucket: 10 msg/s burst, 60 msg/10 s sustained; ping auto-responses never reach the DO. Exceeding it → `error rate_limited` + close **4029**.
  - At most 5 `join`/`host_auth` per socket (the 6th closes with 4029).
  - Pending sockets: the 4th frame closes with 4029.
- **Cleanup**: `startAt ≤ now + 7 d`; a competition with zero seats ever taken is purged at `endAt + 2 h` (else `endAt + 7 d`).
- The organizer code was replaced by §14 and never built.

WP-B:
- `createCompetition` maps 429/403/400/500 codes to `createFailed{error: code}`.
- ShareModal shows localized messages for:
  - `rate_limited` / `quota_exceeded`: "Liian monta kisaa juuri nyt, yritä myöhemmin" / "Too many competitions right now, try again later";
  - `bad_starter` and `server_misconfigured`.
- CompetitionClient: on close 4029, or after 3 connects in a row without `welcome`, back off ≥ 10 s with jitter; never tight-loop.

## 14. Addendum: TOTP organizer gate (implemented; ⚑ CR-1 open)
WP-A:
- **Secret** `COMPETITION_TOTP_SEEDS` = comma-separated `label:BASE32SEED` (label `[a-z0-9_-]{1,32}`; seed RFC 4648 base32, ≥ 16 bytes decoded).
  - Unset/empty → no gate (the field is ignored).
  - A malformed secret → `500 server_misconfigured` (logged), never "open".
- **Create body field `totp`** (6 digits):
  - Missing → `403 totp_required` (not counted as a failure); wrong → `403 totp_invalid`.
  - RFC 6238: HMAC-SHA1 via Web Crypto, 30 s step, 6 digits (dynamic truncation mod 10^6), steps −1/0/+1 accepted.
  - Every seed is checked, with a constant-time compare of the 6-char strings. The matching label is stored in meta `created_by`.
- **Brute-force guard** in `CompetitionQuota`: count failed attempts per per-IP key per rolling hour; ≥ 5 → `429 rate_limited` before the code is checked. Log when global failures exceed 50/hour; no global lockout and no replay blocking.
  - **⚑ CR-1 (major), as implemented:** the Worker calls `quota.totpBlocked()`, then `await verifyTotp()`, then `quota.totpFailed()` (`src/index.ts` create path). A burst of parallel requests from one IP all pass the check before any failure is recorded, so the 5/h limit doesn't hold. The failure rows also live in SQLite (plus an index), so a spray from many IPs costs account-wide rows written.
  - **Intended:**
    1. One quota RPC `totpAttempt(ipKey, now)` checks and **pre-charges** an attempt synchronously (no `await` in between).
    2. The Worker verifies the code.
    3. On success, `totpRefund(ipKey, attemptId)` gives the attempt back.
    4. Counters stay in memory (`Map` of timestamps). Eviction resets them; that is acceptable.
- **Brute-force math:**
  - Each attempt succeeds with probability ≤ 3k/10^6 (k seeds, ±1 window).
  - With 5 attempts/h per IP key, that is ≤ 1.5·10^-5·k per hour per key.
  - A success yields one competition.
  - Without CR-1 the per-key bound doesn't hold; without CR-5 the key space of one IPv6 host is unlimited.
- **Enrollment:** `scripts/totp-new.ts` + `npm run totp:new -- <label>` prints the base32 seed, the `otpauth://totp/Palikkaharrastajat:<label>?secret=…&issuer=Palikkaharrastajat&algorithm=SHA1&digits=6&period=30` URI and the secret line.
- **Tests:**
  - RFC 4226/6238 vectors. Appendix B lists 8-digit codes; compare the last 6 digits.
  - ±1 window, multi-seed + label.
  - missing/invalid/misconfigured; per-IP lockout.
  - With CR-1: a parallel burst, and refund on success.
- **README:** enrollment, rotation and revocation.

WP-B:
- On `totp_required`/`totp_invalid` show a "Varmistuskoodi / Verification code" field: 6 digits, `inputmode="numeric"`, `autocomplete="one-time-code"`.
- The code is sent only when complete, never stored, and cleared after `totp_invalid` and after success. Localized messages.

## 15. Addendum: simplify create limits when TOTP is on (orchestrator, normative; implemented)
- WP-A: the global `CompetitionQuota` create caps (daily creates / max active) and the per-IP `POST /competition/create` edge limit apply **only when `COMPETITION_TOTP_SEEDS` is unset/empty**. With TOTP configured, creation is gated by the TOTP check and its per-IP failed-attempt lockout (§14). Everything else in §13 stays unconditional. Tests: quota enforced without seeds, bypassed with seeds.
  - Review open question Q2 recommends keeping the per-IP edge limiter on even with TOTP. It costs nothing, never bothers an organizer, and without it every guess reaches the quota DO, so it bounds DO-request burn.
- WP-B: no change.

## WP-A deviations / notes (folded into §3–§5 in rev. 2; kept as the implementation record)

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
- `model`/`thumb` **before `startAt`** get `error not_started{seq?, frame, retryInMs}` (no store, no fan-out).
  Earlier they were ignored silently, which could leave the client's save state at "Saving…" (code review #3);
  the client shows no toast for `not_started` and sends the frame again.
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
  `npm test`. (Rev. 2: CR-8.)
- Not verified: production Workers Rate Limiting (only the local simulation), DO eviction/hibernation wakes
  (wrangler dev doesn't evict; reconstruction is code-reviewed only), the 3 s alarm flush while sockets stay open
  (flush-on-close and persistence are tested), and the actual purge (hours away).

### Review fixes (rev. 2: CR-1, CR-5, CR-6, CR-7, CR-8) — done
- **CR-1**: the TOTP lockout is in `CompetitionQuota` memory (`AttemptLedger`, no SQLite rows). The Worker
  calls `totpAttempt(key)` — one synchronous RPC that checks and pre-charges — before verifying the code, and
  `totpRefund` after a correct code. A request without `totp` only reads `totpBlocked` (locked → `429`, else
  `403 totp_required`; not charged). Integration: 12 parallel wrong codes from one IP → exactly 5 `totp_invalid`
  + 7 `rate_limited`; 7 correct codes from one IP all succeed (refunded).
- **CR-5**: `limiterKey(ip)` keys IPv6 by /64 (IPv4-mapped IPv6 → the IPv4 address); used by the WS and
  create edge limiters and the TOTP lockout.
- **CR-6**: `now − 15 min ≤ startAt`, stored as `max(startAt, now)` (`endAt` follows).
- **CR-7**: set starters with an empty kit or any kit count of 0 → `400 bad_starter`.
- **CR-8**: `test-phase2.ts` now sends an origin from the default allowlist
  (`https://muistio.palikkaharrastajat.fi`) instead of `http://localhost:5173`. Not via
  `--var ALLOWED_ORIGINS` as suggested: an explicit allowlist also rejects origin-less requests, which most of
  that suite sends. `npm test` passes as a whole.

### §17 decisions — done (WP-A)
- WS upgrades 120 / 60 s per IP; the per-IP create edge limit applies with and without TOTP (the global quota
  still only without); `buildMinutes` 1–120; `FLUSH_DELAY_MS = 10000` (synchronous flushes unchanged).
- `accepted { modelAt, bricks }` goes to the participant for every accepted model; for an unchanged model it
  carries the stored `modelAt`. Rejected, throttled, pre-start and post-grace models get none.
- Fixture JSON (36 payloads, 40 cases, 13 `starters`) copied byte-identically; every payload, case and starter
  expectation agrees with the TS implementation (no disagreements).

## WP-B deviations / notes (continued): client (§2, §6, §12–§14) (folded into §6 in rev. 2)
- Elm event constructors are `WelcomeEvent`, `JoinedEvent`, `CountsEvent`, `ErrorEvent` (the plain names are
  the payload type aliases); `Seat`, `SeatRemoved`, `Resync`, `SettingsChanged`, `HostOk`, `Status`, `Created`,
  `CreateFailed`, `Unknown` as planned. Main-level competition tests live in `tests/CompetitionTest.elm`
  (not `PlayTest.elm`); `NewCompetition` is `ShareModal.ResetGame`; `GridResized` reuses the existing
  `WindowResized` (onResize + initial `getViewport`).
- Flags: `competition = {roomId, role: "participant"|"spectator"}`; a host is a spectator whose stored key
  `competition.js` sends as `host_auth`; Elm switches to host controls only on `host_ok`.
- No ack exists for an accepted `model`, so "a thumbnail once after the first accepted model" is: the first
  thumbnail goes 1.5 s after the first sent model unless `rejected_build` arrived (which cancels it).
  `throttled` did not say which frame it throttled; the client retried the type of the last frame it sent.
  Superseded: `throttled` now carries `frame` and `seq` (§3.2), and the client falls back to the last frame
  type only for a server that sends neither.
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

## 16. Review changelog
Format: section — change — why — impact on WP-A / WP-B. Evidence and severity: `competition-mode-review.md`.

1. §6.3, D7, §7.5, §6.4 — **(rev. 2)** Set competitions disable Paste/Duplicate/Group/Ungroup/ToggleGroupLock/recolour for participants; optional JS pre-send validation. — Normal UI produces builds the server rejects (unguarded Paste over the kit; grouping → new submodel + loose reference; glued+loose groups counted as glued client-side), causing reject→resync loops. — WP-A none / WP-B **major**.
2. §6.3 ShareModal, §4.3 — **(rev. 2)** Set starters explode loose submodel references; create disabled for empty-kit set bases; fixture for a grouped PartialSet. — A PartialSet board with grouped loose parts fails rule 4 on its own starter (server answers `bad_starter`); an empty kit opens as a fully glued fixed model. — WP-A none / WP-B minor.
3. §3.1 — ⚑ CR-7: refuse set starters with an empty kit or a 0 count. — Participants of such a competition can't build (fixed model) or can never resubmit (encoder clamps 0→1 → `kit_changed`); today 0-count entries "count as absent". — WP-A minor / WP-B none.
4. §14, §5 — ⚑ CR-1: TOTP lockout must be atomic (pre-charge + refund in one synchronous RPC) and kept in memory. — Check (`totpBlocked`) and record (`totpFailed`) are separate RPCs with the async HMAC in between, so a parallel burst bypasses 5/h; SQLite failure rows let a spray burn the shared write quota. — WP-A **major** / WP-B none.
5. §3, §13 — ⚑ CR-5: per-IP keys truncate IPv6 to /64. — Per-address limits are meaningless for IPv6. — WP-A minor / WP-B none.
6. §3.1, §7.4 — ⚑ CR-6: accept `startAt ≥ now − 15 min` and clamp to `now`. — A host whose clock is > 60 s slow gets 400 for "start now", contradicting the ±10 min skew criterion. — WP-A minor / WP-B none.
7. §5, §7.12 — ⚑ CR-8: repair the pre-existing `test-phase2.ts` origin failure. — `npm test` can't pass otherwise. — WP-A minor / WP-B none.
8. D9, §6.1, §7.13 — **(rev. 2)** JPEG fallback for thumbnails. — Safari/iOS `toDataURL('image/webp')` returns PNG; the server only accepts WebP/JPEG, so iPads would have no thumbnails (`main.js` `captureThumb` loops WebP only). — WP-A none / WP-B minor.
9. §6.3 ShareModal, §7.1 — **(rev. 2)** Host link collapsed by default. — The share dialog is often projected; a visible host key lets anyone become host. — WP-A none / WP-B minor.
10. §3.1/§3.2/§4/§5 — Folded the WP-A behaviour into the spec: check order on create; wrong-role errors; silent pre-start/identical models; `bricksOf(starter)` for new seats; rule order; `normaliseName`; UTF-8 names; strictness list; detail shapes; per-seat throttles; immediate `counts` after kick; HTTP error shapes. — Implementers documented these as deviations; the spec was silent or vaguer. — none / none.
11. §3.2, §6.1, §6.3 — Folded the WP-B behaviour: close-code reactions (4001/1001 terminal), failed-connect backoff, reconnect keeps the local board, thumbnail heuristic without ack, ≤ 2 joins per socket, Elm constructor names, `CompetitionTest.elm`, presentation Esc. — Same. — none / none.
12. §3.2 — `host_auth` stays spectator-only (baseline); noted that a room at the 200-spectator cap locks the host out. — Rare; accepted. — none / none.
13. D5, §11 — Kick is "free this seat", not a ban (client deletes the token, baseline). — Made explicit. — none / none.
14. §8 — Cost section rewritten: quotas are account-wide; the 3 s alarm flush is worst ≈ 60 k rows/h + alarm writes; mitigations listed. — The old text understated how one long competition can exhaust the day for notes signaling too. — none (optional WP-A improvement) / none.
15. §4.3, "WP-B deviations / notes" — The reference module should decode UTF-8, use `normaliseName` and the §4.2 order; add a non-ASCII submodel fixture. — It decodes Latin-1 and checks main glued before submodel names. — WP-A none (already correct; copies the fixture) / WP-B minor.
16. §11, §13, §15 — User decisions moved to review Q1–Q5 (WS limit 30→120, create limiter with TOTP, `buildMinutes` cap, per-competition name prompt, `accepted` ack). — Trade-offs the orchestrator/user own. — pending / pending.

## 17. User decisions on review open questions (2026-12-20, normative)
- **Q1** Per-IP competition WS-upgrade limit: 30 → **120 / 60 s**.
- **Q2** Per-IP `POST /competition/create` edge limit (5 / 60 s) **stays on even with TOTP** (reverses that part of §15; the global quota still applies only without TOTP).
- **Q3** `buildMinutes` max **120** (was 240) on server validation and in the share dialog; storage flush interval **~10 s** (was 3 s; `FLUSH_DELAY_MS = 10000`), still synchronous flush on end_now / participant close / endAt+grace.
- **Q4** Name prompt **once per competition**: on the first join of each room the prompt is shown prefilled with the stored `brickplay.playerName`; re-joining the same room (token for that room already stored) doesn't ask again.
- **Q5** New server → participant message **`accepted`** `{ modelAt, bricks }`, sent for every accepted `model` (including an identical model that is silently accepted without fan-out). Client tracks saved / unsaved state, shows it subtly in the timer pill area, sends the first thumbnail after the first `accepted` (replacing the 1.5 s heuristic), and the final "Rakennelmasi on tallennettu / Your build is saved" only when the last pushed model has been accepted (else "Viimeisimmät muutokset eivät ehtineet tallentua / Your latest changes may not have been saved").
- Fixtures: the shared JSON gained a top-level `starters` list (13 entries, expect ok/bad_starter) — server tests must use it.
