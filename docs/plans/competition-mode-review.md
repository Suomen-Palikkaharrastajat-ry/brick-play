# Competition mode — plan review (rev. 2)

Scope: `competition-mode.md` §1–§15, the addenda, and both implementers' deviation notes. Each was checked
against the source of truth:
- `vendor/brick-studio/packages/brick-frame-studio/src/Studio/HashPayload.elm`, `src/Link.elm`, `src/Main.elm`;
- `LDraw/Document.elm`, `Studio/Core.elm`;
- WP-A code at notes `42f6402` and WP-B code at brick-play `154d898`;
- `@cloudflare/workers-types` and wrangler 4.158 in `notes/signaling/node_modules`.

Following the coordinator's instruction, implemented WP-A behaviour is the baseline. Defects in that code are
listed as **CR-n** (code-review findings) instead of being silently respecified. Plan changes are listed in
plan §16.

## A. Verified correct (no change)
- **§4.1 byte layout matches `HashPayload.encode`/`decode`:**
  - magic/version/flags;
  - part dict with `stripDat` on encode and `ensureDat` on decode;
  - u16LE colours;
  - glued → loose → kit → submodels order;
  - per-list delta reset (`foldl … {prevX=0…}`);
  - zigzag LEB128;
  - rotation layouts (0x80 + 3 × i16 for quaternions; yaw never written).
- **Kit block** is read only when Puzzle and the kit flag are both set (`decodeKitSection mode hasKit`), and counts are clamped 1–255 on encode.
- **The set-mode client sends `Link.partialSetHash doc inventory`** (`liveHash`, `Main.elm` ~1212). That is Puzzle + the full starter kit + glued and loose placements, which is exactly what §4.2 rules 1, 2, 5 and 6 expect. Free competitions send `Link.freeHash` (no checks needed).
- **Kit counting matches `remainingForItem`:**
  - it counts `Document.placements`, i.e. all submodels and not flattened;
  - it excludes transitively glued placements;
  - references never match a kit item.
- **Duplicate kit keys** (case variants of the same file) are summed on the server, which matches the client's per-item counting.
- **Protocol coverage:** every message, field and code used in §5/§6 is defined in §3 after the fold. Attachments are far below 2 KB. Rows (≤ 40 KB + 60 KB) are far below the 2 MB SQLite row limit. Values are bound, so the 100 KB statement limit is not an issue. The JSON frame cap of 64 KiB is above the largest message (~60 KB thumb).
- **DO lifecycle:** the constructor writes nothing for unknown rooms; `deleteAlarm()` runs before `deleteAll()`; the 3 s alarm flush is below the ~10 s hibernation idle time.
- **Host key and seat tokens:** 192-bit random values, stored as SHA-256 hashes, compared in constant time. The host key is never sent in a URL query.

## B. Findings

| # | Severity | Finding | Evidence | Resolution |
|---|----------|---------|----------|------------|
| 1 | **blocker** (for set competitions) | Normal client UI produces builds the server rejects, causing a reject → resync → repeat loop. (a) Paste is enabled and unguarded in set mode, so copy+paste exceeds the kit. (b) Group creates `submodelN.ldr` plus a loose reference → `submodels_changed`. (c) Grouping a glued part with loose ones makes the client treat all of them as glued: an unlimited dock locally, `glued_changed` on the server. Glued parts are selectable (`Core.elm` ~2999 "a press on it still selects it"). | `src/Main.elm:2513` (`Paste -> runCore Core.pasteClipboard`), `:2526` (`Group`), `:8242` (`setPasteEnabled (isFree \|\| not (List.isEmpty inventory))`); `Core.groupSelection` (`Core.elm` ~1500); `Document.gluedPlacementIds` (`isGluedOrHasGluedMember`) | Plan §6.3 "set-competition editing" (rev. 2): disable paste/duplicate/group/ungroup/ToggleGroupLock/recolour for set participants; optional JS pre-send validation. **WP-B.** |
| 2 | **major** (CR-1) | The TOTP brute-force lockout is not atomic. `totpBlocked` → `await verifyTotp` → `totpFailed` are separate steps, so N parallel requests from one IP all pass the check, and the 5/hour bound doesn't hold. The failures are also SQLite rows plus index rows. With TOTP on there is no edge create limiter (§15), so a spray from many IPs burns the account-wide rows-written and DO-request quotas shared with notes signaling. | `notes/signaling/src/index.ts:323,330,332`; `src/competition-quota.ts:30-31` | Plan §14: one synchronous `totpAttempt` pre-charge, `totpRefund` on success, in-memory counters; add a parallel-burst test. **WP-A code review.** |
| 3 | major | Set starters built from a PartialSet board that contains grouped loose parts carry an unglued submodel reference. The server refuses them (`bad_starter` via self-validation), so the host can't create the competition and has no clue why. | `ShareModal.gameStarterPayload` only glues transitively glued parts; `Link.partialSetPayload` keeps loose references | Plan §6.3 (rev. 2): explode loose references when preparing a set starter; add a fixture. **WP-B.** |
| 4 | major | iOS/Safari can't encode WebP via `canvas.toDataURL` and returns PNG. The server accepts only WebP/JPEG, so iPad participants never get a thumbnail. | `brick-play/main.js:477` (WebP only) | Plan D9/§6.1 (rev. 2): JPEG fallback when the prefix isn't `data:image/webp`. **WP-B.** |
| 5 | minor (CR-7) | Set starters with an empty kit (`Link.fixedModelHash` gives `Just []`; PartsSet from an all-glued free build) are accepted. brick-play's `init`/`applyPayload` turns "Puzzle + empty kit" into a fully glued fixed model, so nobody can build. A starter kit count of 0 is "treated as absent", but the client re-encodes it as 1 (`clamp 1 255`) → `kit_changed`. | `brick-payload.ts:391`; `HashPayload.elm:1070`; `Main.elm` init `not free && List.isEmpty inventory` | Plan §3.1: refuse with `bad_starter` (**WP-A code review**); the client disables create for empty-kit bases (**WP-B**). |
| 6 | minor (CR-6) | `startAt < now − 60 s` → 400. A host device whose clock is more than 60 s slow can't "start now", which contradicts acceptance §7.4 (±10 min skew). | `competition-logic.ts:29` `START_PAST_SLACK_MS = 60 * 1000` | Plan §3.1: accept `now − 15 min`, store `max(startAt, now)`. **WP-A code review.** |
| 7 | minor (CR-5) | Per-IP limiter keys use the full `CF-Connecting-IP`. With IPv6 one host controls a /64, so the WS, create and TOTP limits are per-address and easily multiplied. | `index.ts:272` | Plan §3/§13: key IPv6 by /64. **WP-A code review.** |
| 8 | minor (CR-8) | The pre-existing `test-phase2.ts` fails (CORS origin `http://localhost:5173` is not in the defaults), so `npm test` and acceptance §7.12 can't pass. | WP-A notes "Tests / verification" | Fix the harness (`--var ALLOWED_ORIGINS`). **WP-A.** |
| 9 | minor | The host link is always visible in the share dialog after creation. The dialog is often projected, so anyone photographing the screen becomes host. | `ShareModal.elm:1943` | Collapse it behind "Näytä isännän linkki" (rev. 2). **WP-B.** |
| 10 | minor | The JS reference validator decodes part names as Latin-1 and uses a different rule order (main glued before submodel names). It would disagree with Elm/TS on non-ASCII submodel names and on multi-violation builds. It is test-only, but it is the "independent" cross-check. | `tests/competition-reference.mjs:44` | Use UTF-8, `normaliseName` and the §4.2 order; add a non-ASCII fixture. **WP-B.** |
| 11 | minor | The cost budget understated writes: the 3 s alarm flush is worst ≈ 60 k rows per building hour, plus a billed `setAlarm` per cycle. The rows-written, rows-read and DO-request quotas are **account-wide** (notes' `Room`/`CollabRoom` too), so one long busy competition (up to 240 min) can exhaust the day and break notes signaling. | plan §8 (old); `competition-room.ts` `scheduleFlush` → `setAlarm` | §8 rewritten; optional `setTimeout` 10 s flush; Q3. |
| 12 | minor | No acknowledgement for accepted models. The thumbnail uses a 1.5 s heuristic, and the "Rakennelmasi on tallennettu" overlay can be wrong when the final push is rejected or arrives after the grace window. | WP-B notes; §3.2 | Documented; Q5. |
| 13 | minor | Shared school tablets reuse the stored global `brickplay.playerName` without a prompt, so the next child appears on the projected grid under the previous child's name. | D12; `main.js:180` | Q4 (cheap fix: prompt once per competition, prefilled). |
| 14 | note | The WS upgrade limit of 30/60 s per IP is low for a classroom behind one NAT. 30–50 devices reconnecting after a Wi-Fi blip, with rejected attempts also counted, can take minutes to get back in. | `wrangler.toml:45` | Q1. |
| 15 | note | `host_auth` requires `spectate` first, so a room at the 200-spectator cap locks out its host. | `competition-room.ts` `spectate` cap | Accepted; documented (§3.2). |
| 16 | note | Kicked clients delete their token (`competition.js:366`), so a reload takes a fresh seat; kick is not a ban. | — | Documented (D5). |
| 17 | note | `online` stays true for a sleeping phone until TCP times out. | — | Optional: check `getWebSocketAutoResponseTimestamp` age (§11). |
| 18 | note | Spectators see typed names and builds for up to 7 days to anyone with the 7-char room id (≈ 35 bits; upgrades are rate-limited). | — | Acceptable; hint text for names suggested (Q4). |
| 19 | note | Scope check: nothing to cut. The quota DO plus TOTP plus per-socket buckets are on the heavy side for the threat, but they are implemented and tested. Simplification candidate: if TOTP is always configured in production, the global quota path could be dropped later. | — | — |

## C. Plan changes by work package (forward to implementers)

**WP-B (brick-play, still implementing):**
1. Set-competition editing restrictions: no paste, duplicate, group/ungroup/ToggleGroupLock or recolour for set participants (§6.3). Optionally, pre-send validation with the reference validator.
2. `gameStarterPayload`: explode loose submodel references for set bases; disable create when a set base has an empty kit (§6.3).
3. `captureThumb`: JPEG fallback when WebP isn't produced (D9, §6.1).
4. Host link collapsed by default in the share dialog (§6.3).
5. Fixtures (§4.3): a non-ASCII submodel payload and a grouped-PartialSet starter. Reference module: UTF-8 names, `normaliseName`, §4.2 rule order. Hand the updated JSON to WP-A.
6. Tests per §6.4 (new items: collapsed host link, starter preparation, disabled actions, JPEG fallback).

**WP-A (notes/signaling, code-review follow-ups):**
1. CR-1 (major): atomic, in-memory TOTP attempt pre-charge + refund; parallel-burst test.
2. CR-7: `bad_starter` for an empty kit or any 0 count in set starters; tests.
3. CR-6: `startAt` slack of 15 min, clamped to `now`.
4. CR-5: IPv6 /64 limiter keys.
5. CR-8: repair the `test-phase2.ts` origin.
6. Copy the updated fixture JSON when WP-B publishes it.
7. Optional: `setTimeout` flush at ~10 s instead of the 3 s alarm (§8).

## D. Open questions for the user
- **Q1.** Raise the per-IP WS-upgrade limit from 30 to 120 per minute, so that a classroom behind one school NAT can reconnect at once?
- **Q2.** With TOTP configured, keep the free per-IP create edge limit (5/min) anyway, reversing that part of §15? It protects the account-wide DO request quota and never affects an organizer.
- **Q3.** Cap `buildMinutes` at 120 (today 240), and/or switch the flush to ~10 s, to keep one competition from exhausting the free plan's daily rows-written (shared with notes)? Or plan on Workers Paid for event days?
- **Q4.** On shared tablets, show the name prompt (prefilled) on the first join of each competition instead of only when no name is stored?
- **Q5.** Add an `accepted{modelAt,bricks}` server message, so the client knows a build was saved? This is a small change on both sides; it replaces the thumbnail heuristic and makes the "saved" overlay truthful.
