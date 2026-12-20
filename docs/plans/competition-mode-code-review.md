# Competition mode — code review and end-to-end test

Scope:
- brick-play `claude/share-game` (`git diff main...HEAD`): `competition.js`, `main.js`, `src/BuildGame.elm`, `src/Competition.elm`, the competition parts of `src/Main.elm`, `src/ShareModal.elm`, `src/Ports.elm`, the tests, the fixture generator and the fixtures.
- notes `claude/competition-room` (`git diff main...HEAD -- signaling`), reviewed at `54b5aa6`, which includes the §17 changes.

Everything below was checked against the code, not against the implementers' notes. Line numbers refer to the reviewed commits (notes `54b5aa6`, brick-play `8431add`) unless the finding is marked fixed.

## Findings

| # | Severity | Finding | Evidence | Status |
|---|----------|---------|----------|--------|
| 1 | **blocker** | **Rooms could be created without passing the create gates.** The public route `/competition/:id` forwarded every method to the room object. `CompetitionRoom.fetch` creates the room on any `POST`. So `POST /competition/ANYID` with a create body skipped the TOTP gate, the per-IP create limit and the global quota, and took `createdBy` from the client. This was reproduced against `wrangler dev`: `POST /competition/BYPASS1` → `201`. | notes `src/index.ts:223-239` (forwards `request` unchanged); `src/competition-room.ts:236` (`if (request.method === "POST") return this.create(...)`) | **fixed** in notes `5b2c721`. The room route now answers `405` to anything but `GET`. The room creates only when the Worker's internal `X-Competition-Create` header is present, and the Worker sets that header only on its own `/competition/create` path. New integration test "2b": `POST` → `405` (with and without the header), and the room doesn't exist afterwards. After the fix, the e2e curl got `405`. |
| 2 | **major** | **Accepted builds could be lost when the object hibernates.** With §17's `FLUSH_DELAY_MS = 10000`, `scheduleFlush` set a storage **alarm** 10 s ahead. The dirty map exists only in memory. An object with only hibernatable sockets and nothing pending becomes eligible to hibernate after about 10 s idle, which discards memory, and a stored alarm doesn't keep it awake. A participant who builds and then pauses could have an acknowledged (`accepted`) build silently replaced by an older one when the alarm wakes a freshly constructed object. Each cycle was also a billed `setAlarm`. | notes `src/competition-room.ts:223-227` (`scheduleFlush` → `rearm` → `setAlarm`) | **fixed** in notes `fc84b64`. The flush now runs from an in-memory `setTimeout` (FLUSH_DELAY_MS). The pending timer keeps the object from hibernating until the write, and there are no alarm writes per cycle. The alarm stays for the end + grace flush and the purge. The synchronous flushes (end_now, participant close, alarm) are unchanged. `wrangler dev` doesn't hibernate, so this is code-reviewed and covered by the existing persistence tests, not by a hibernation test. The README was updated. |
| 3 | minor | The client's save state can stay "Tallennetaan…" (saving) for good if a model reaches the server just before `startAt` by server time. The client pushes only when its own offset clock says Building, but the server ignores pre-start models **without a reply**. `inflight` keeps a stale entry, so every later `accepted` shifts the wrong one and `saved` never becomes true. The final overlay would then say "may not have been saved". This needs a clock-offset error at the very first edit, so it's unlikely. | brick-play `competition.js:367-376` (`inflight.shift()` per `accepted`); notes `competition-room.ts:625` (silent return) | **fixed** in notes `e5d95f2` and brick-play `37551ea`. `model`/`thumb` carry a per-socket `seq`; the server echoes it in `accepted` and in every error for that frame. A pre-start model now gets `error not_started {seq, frame, retryInMs}`; the client keeps it pending and resends it after `retryInMs` or on the start `settings`. In-flight models are a `seq → payload` map, and "saved" means all of them are resolved by `accepted`. Tests: integration (`not_started` for model and thumb, then the resend is acknowledged by seq) and `competition.test.mjs` ("not_started keeps the model pending…", "…the start transition sends the pending model at once"). The e2e run checks `not_started` with seq. |
| 4 | minor | `throttled` doesn't say which frame it throttled. The client guesses from `lastFrameType`. If a thumb is throttled while a model was sent after it, the model's `inflight` entry is dropped and the model is resent. This self-heals: the server answers the identical resend with `accepted`. In practice it only happens when the 15 s client thumb pacing and the 10 s server floor disagree after a reconnect. | `competition.js:423` | **fixed** in notes `e5d95f2` and brick-play `37551ea`. `throttled` (like every error for a model/thumb frame) carries `frame` and `seq`, and the client retries only that kind. A throttled thumbnail used to be dropped (`sendThumb` returned early); now it is actually retried. Tests: integration (thumb throttled → `frame: "thumb"`), and `competition.test.mjs` (a throttled thumbnail leaves a model in flight alone; a throttled model is resent even when a thumbnail went out last). |
| 5 | minor | Accessibility: the name input had no accessible name (only a placeholder-less heading nearby), and the participant overlays (waiting / full / ended / kicked / replaced / time's up) weren't announced. | `src/Main.elm` name prompt input, `overlayCard` | **fixed** in brick-play `85a2a96`: `aria-labelledby="name-prompt-title"` on the input, and `role="status" aria-live="polite"` on the overlay. Tests were added in `CompetitionTest.elm`. |
| 6 | minor | The TOTP lockout lives only in the quota object's memory. A quota object with no sockets is evicted after roughly a minute or two idle, so an attacker who spaces guesses a few minutes apart is never locked out. That gives tens of guesses per hour per IP instead of 5, still behind the 5/min edge limit. The plan accepts "eviction resets them". The resulting bound is ≈ 3·10⁻⁶·k per guess, so the risk is low, but the "5/h" in the README overstates it. | notes `src/competition-quota.ts:72-95` | **fixed (docs)** in notes `06e5801`. The README now says the lockout holds only while the quota object stays in memory, that spaced-out guesses may never be locked out, and that the 5/min per-IP create edge limit still applies. No code change; the plan (§14) accepts this. Persisting the counter for locked keys only remains an option. |
| 7 | note | Thumbnails: the server validates `^data:image/(webp\|jpeg);base64,[A-Za-z0-9+/]+={0,2}$` and ≤ 60000 chars. Elm sets them as the `src` property. There is no XSS path. Names are stripped of Cc/Cf/Zl/Zp, capped at 24 code points and rendered as Elm text. | `competition-logic.ts` `THUMB_RE`, `sanitizeName` | ok |
| 8 | note | Checked and correct: <ul><li>protocol fields between the worker, `competition.js` and `BuildGame.eventDecoder` (welcome/joined/resync/settings/seat/seat_removed/counts/host_ok/accepted/error; partial `seat` merge);</li><li>the close-code reactions;</li><li>the join decision order;</li><li>the per-seat throttle floors;</li><li>the end + 5 s grace;</li><li>the 4001 replace handling (closed set, so no spurious offline);</li><li>the kick fan-out;</li><li>constant-time host key compare and SHA-256 at rest;</li><li>the constructor rebuild from SQLite without writes for unknown rooms;</li><li>purge (`deleteAlarm` → `deleteAll`);</li><li>the Elm guards: `blockedInSetCompetition`, the `setCompetitionGuard` safety net, `competitionLocked` in `runCore`/`placePart`/`StudioMsg`;</li><li>the final push once on the Building → Finished tick;</li><li>the starter preparation (transitive glue, exploded loose groups);</li><li>the empty-kit create guard;</li><li>the collapsed host link.</li></ul> | — | ok |
| 9 | cosmetic | In presentation mode after the end, "Aika loppui" appeared twice in the header: in the big timer and in the phase label next to it. | `src/Main.elm` presentation header; old `10-presentation.png` | **fixed** in brick-play `b472c75`. The phase label is shown only while waiting or building, and the big timer stays. Test in `CompetitionTest.elm`, an e2e check, and `10-presentation.png` refreshed. |

## End-to-end (real stack)

Setup:
- `wrangler dev --port 8787 --ip 0.0.0.0 --var ALLOWED_ORIGINS:"http://localhost:5175 http://127.0.0.1:5175"`, without TOTP seeds. The TOTP gate is covered by `test-competition.ts` §16/16b.
- `VITE_SIGNALING_URL=http://127.0.0.1:8787 make dev WATCH_PORT=5175`.
- Headless Chromium (SwiftShader). Five isolated browser contexts: host, three participants, one spectator.
- The script is `docs/plans/e2e/competition-e2e.py`. It patches `WebSocket` only to record frames and to send the devtools-style model.

Scenario:
1. The host opens a Puzzle board (fixture `set-base` as `#b/…`).
2. In the share dialog: Kisa, max 2, start about 2 min ahead, 3 min building. Create.
3. The host link is collapsed. Revealed, it opens the host view, which rewrites to `/watch` and gets the host controls on `host_ok`. (Since the S2-3 fix the host view rewrites to `/host` and `/watch` is never host.)

Results: **20/20 checks passed after the fixes** (also 20/20 before; the bugs above were not on that path).

Re-run after the `seq` fixes (notes `06e5801`, brick-play `b472c75`): **23/23**. The three new checks:
- a devtools model before the start gets `not_started` with its `seq`, `frame` and `retryInMs`;
- the client's models carry `seq` and every `accepted` echoes one;
- the presentation header says "Aika loppui" once.

`POST /competition/BYPASS3` → `405`. Only `10-presentation.png` changed visibly, so only it was refreshed.

| Check | Result |
|-------|--------|
| Host link collapsed by default; host URL → `/watch`; host controls after `host_ok` | pass |
| Participants 1 and 2 (`#/game/ROOM/b/IGNORED`) are prompted for a name and seated. Participant 3 gets "Kisa on täynnä" (`03-third-full.png`) | pass |
| Locked while waiting; host **Start now** → building, End-now button shown | pass |
| Dock placements accepted; the pill shows "Tallennettu" (saved) (`04-participant-building.png`) | pass |
| A late spectator sees both seats with live `seat` updates and WebP thumbnails (`05-spectator-grid-building.png`) | pass |
| An over-kit model (`set-one-too-many`) sent on the socket → `rejected_build/kit_exceeded` + `resync` + the toast (`06-participant-resync.png`) | pass |
| Ctrl+A/C/V in a set competition sends nothing rejectable (still exactly one rejection) | pass |
| Host **kick** seat 2 → kicked overlay; the grid drops the card; participant 3 reloads and takes the freed seat | pass |
| Host **End now** → no further `model` frames from participant 1 after clicking the dock (4 → 4). Overlay "Aika loppui! Rakennelmasi on tallennettu." (`08-participant-ended.png`) | pass |
| Spectator reload after the end still shows both builds and thumbnails; presentation mode (`10-presentation.png`) | pass |
| `POST /competition/BYPASS2` after the fix → `405` | pass |
| Model before the start → `not_started` with `seq` (re-run) | pass |
| Models carry `seq`; `accepted` echoes it (re-run) | pass |
| Presentation header shows "Aika loppui" once (`10-presentation.png`, re-run) | pass |

Screenshots (`docs/plans/e2e/`):
- `02-share-dialog-created.png`
- `03-third-full.png`
- `04-participant-building.png`
- `05-spectator-grid-building.png`
- `06-participant-resync.png`
- `08-participant-ended.png`
- `10-presentation.png`

Not exercised end to end:
- Wi-Fi drop / reconnect;
- a second tab of the same seat (4001; covered by integration tests);
- Safari/iPad JPEG thumbnails (unit-tested only);
- the TOTP field in the UI;
- hibernation/eviction (not simulated by `wrangler dev`);
- the waiting → building transition by clock (Start now was used).

## Tests
After the `seq` fixes:
- brick-play `devenv shell -- make test`: fixture check, elm-format and elm-review clean; elm-test **570 passed**; node tests **149 passed**.
- notes/signaling `npm test`: unit **51 passed**; competition integration **160 checks passed**; phase 2 **49 passed**.
- `cmp` of the two fixture copies: identical (untouched).

Before them:
- brick-play `devenv shell -- make test`:
  - fixture check, elm-format, elm-review clean;
  - elm-test **569 passed**;
  - node tests **139 passed**.
- notes/signaling `npm test`:
  - unit **50 passed**;
  - competition integration **150 checks passed** (3 new);
  - phase 2 **49 passed**.
- `cmp` of the two fixture copies: identical (untouched).

## Phase 2 stage 1 (F5 "+5 min", F4 export)

Scope: notes `c30b6af` (`extend`), brick-play `9fed70f`, `01f48c2`, `de3b7e4`, `45b606d` (`Competition.elm`, `CompetitionExport.elm`,
`contact-sheet.js`, `main.js`, `competition.js`, `Main.elm`, tests, e2e). Checked against `competition-phase2.md` §2.2/E9/E10, the
user decisions and the stage 1 client notes.

| # | Severity | Finding | Evidence | Status |
|---|----------|---------|----------|--------|
| S1-1 | **major** | **A late "+5 min" left the participant without a final push at the new end.** The server accepts `extend` up to `endAt` by its clock. A participant whose tick had already passed the old end (clock offset, latency, a host who taps at the last second) had sent the final build and set `finalSent = True`. The `settings` frame reopened building (overlay gone, edits allowed), but `finalSent` never reset, so at the new end there was no final push and no selection clear. Edits in the last ≤ 3 s (the model throttle) could be lost, and the overlay said "saved" based on older state. | `src/Main.elm` `competitionTick` (`not c.finalSent`) | **fixed** in brick-play `ce4646e`: the tick clears `finalSent` whenever the phase is Building again. Test in `CompetitionTest.elm` (end → late extend → building open, no overlay, `finalSent` false → new end pushes again). |
| S1-2 | minor | **A name could break the `.mpd`.** The subfile title line is `0 <name>`. A participant called "NOFILE" or "FILE x.ldr" ended the subfile early or started a new one in MPD readers. "STEP", "!LDRAW_ORG …", "Name: …" were read as commands. | `src/CompetitionExport.elm` `commentText` | **fixed** in brick-play `b0d9243`: such titles (first word `FILE`, `NOFILE`, `STEP`, `BFC`, `!…`, `Name:`, `Author:`, …, any case) are written as `0 // <name>`. Test: four such names parse back to exactly main + four subfiles with one part each. |
| S1-3 | cosmetic | Contact-sheet cards had grey bands above and below the thumbnails. Thumbnails take the participant's viewport aspect (16:10 in the e2e), not the assumed 4:3. | `contact-sheet.js` `THUMB_ASPECT`; old `16-contact-sheet.png` | **fixed** in brick-play `e8f0cd1`: the frame uses the median aspect of the sheet's thumbnails (clamped 1..2, 4:3 without any). Any remaining letterbox bars (e.g. a portrait phone among landscape ones) are filled with the thumbnail's own top-left pixel colour. Tests: `sheetAspect`, layout by aspect, and an exact-fit draw. `16-contact-sheet.png` refreshed. |
| S1-4 | note | A spectator who exports in the first ≤ 5 s after the end (grace window) may get a build from before the final push. The final `seat` update replaces it, and exporting again gives the final one. | `Competition.canExport` (local phase Finished) | accepted |
| S1-5 | note | A build whose bytes decode to no parts is skipped in the `.mpd` but still counted on the contact sheet (as a placeholder with "0 palikkaa"). | `CompetitionExport.buildOf`, `contactSheetCmd` | accepted (harmless) |
| S1-6 | note | Checked and correct: <ul><li>`extend` is host-only (`role spectator && host`, else `forbidden`), Building-only by server time (the grace window is `invalid_state`), integer 1–10, cap 120 → `limit_reached`;</li><li>meta writes `end_at`/`build_minutes`/`purge_at`, `settings` to every socket, `rearm()` moves the end + grace alarm, and quota `setEnd` moves the active window;</li><li>`build_minutes` is reloaded in `load()`, so reconnects get the extended schedule;</li><li>the timers, the waiting overlay and the presentation timer derive from the schedule each render, so they jump at once;</li><li>the toast fires only for a same-start, more-minutes, later-end schedule while still building (not on `start_now`);</li><li>`ExtendTime` is re-checked against `extendState`; the button is disabled at the cap;</li><li>export visibility (host any time, spectators after the end, participants never, only with a build) is enforced in the view and tested;</li><li>`.mpd`: `0 FILE` per subfile, unique lower-case ASCII names (seat prefix, ≤ 24 characters of label, accents folded), main model first with one colour-16 reference per build, builds flattened (submodels and glued groups expanded, colours inherited), an empty export is still a valid main model;</li><li>names on the canvas are drawn with `fillText` (no markup) and shortened with an ellipsis; a missing or broken thumbnail draws a placeholder; 50 entries fit (6 columns, 9 rows);</li><li>Fi/En strings for the button, the toast, the cap hint, `invalid_state`, the export buttons and the sheet.</li></ul> | — | ok |

Tests after the fixes:
- brick-play `devenv shell -- make test`: fixture check, elm-format and elm-review clean; elm-test **595 passed**; node tests **164 passed**.
- notes/signaling `npm test` (no change in this round): unit **52 passed**; competition integration **175 checks passed**; phase 2 **49 passed**.
- The fixtures are untouched (`check-fixtures` passes, no diff).

e2e: same setup as above (`wrangler dev` from notes `c30b6af`, `make dev WATCH_PORT=5175` from the brick-play worktree at `e8f0cd1`). `competition-e2e.py`: **32/32**. Only `16-contact-sheet.png` changed visibly (no grey bands), so only it was refreshed.

## Phase 2 stage 2 (F0 stage, F1 spotlight, F2 names toggle)

Scope: notes `deebaf2` (`stage_set`, `names_set`, `namesShown`, `seats.anon`, schema v2), brick-play `88d357e`, `a97a5f6`,
`dd51dc7` (`competition.js`, `main.js`, `BuildGame.elm`, `Competition.elm`, `CompetitionStage.elm`, `Main.elm`, `ShareModal.elm`,
tests, e2e). Checked against the user decisions and the stage 2 server and client notes in `competition-phase2.md`.
Notes `e0c5aa5` (kerhotila origin) was on the branch during the re-run; it doesn't touch the competition code.

| # | Severity | Finding | Evidence | Status |
|---|----------|---------|----------|--------|
| S2-1 | **major** (UX, requested) | **The host's phone header wrapped into five rows** above the remote sheet: badge and counts, timer, +5 min / End now / Remote, both exports, copy link / presentation. The sheet covered the rest, so the remote wasn't usable one-handed. | old `12-host-remote-phone.png`; `Main.elm` grid header | **fixed** in brick-play `3cc9b9a`. Under 640 px the header is two rows: room, timer and a "more" button (`aria-expanded`, `aria-controls`), then start/end/+5 min and "Ohjaa". Export, copy link, presentation mode, the counts and the names reminder are in the "more" menu. Opening the remote closes the menu and the other way round. The sheet has its own close button (40 px). Tests in `CompetitionTest.elm`. The e2e checks that the phone header is ≤ 110 px with no export button in it (97 px). `12-host-remote-phone.png` refreshed. |
| S2-2 | minor (privacy) | **While names were hidden, the order still told the join order.** Neutral grids, the presentation and the lobby were sorted by seat. The export was in seat order with subfiles `01-rakennelma-7.ldr`, which links "Build 7" to the first child who sat down. E4 introduced `anon` precisely because seat numbers reveal that. (The contact sheet already left the seat number out, but kept the order.) | `Competition.sortedSeats` in `viewCompetitionGrid`, `viewPresentation`, `presentationLobby`; `exportEntries` → `subfileName seat` | **fixed** in `3cc9b9a`. `Competition.displaySeats` orders by `anon` whenever this browser shows neutral labels (non-hosts while hidden, and the host's presentation). `exportEntries` orders and numbers by `anon` while hidden (`ExportEntry.number`, so the subfile is `02-build-2.ldr`), but only when every build has an `anon`, so names stay unique. The seat number stays in the DOM `data-seat` and on the wire, but it isn't shown. Tests: grid and presentation order, and the export numbers hidden vs. shown. |
| S2-3 | minor (privacy, mitigated) | **A projector opened in the creator's browser is a host screen.** The host key is in `localStorage` per room (`brickplay.game.ROOM.host`), so `#/game/ROOM/watch` in the same browser profile authenticates as host. Its normal grid shows "Aino #1 (Rakennelma 2)" while names are hidden. Presentation mode on the host's device is neutral (by design), but nothing told the host that the plain grid isn't. | `main.js` `competitionHostKey`; `Competition.gridLabel` | **fixed** (decided). `#/game/ROOM/watch` never sends `host_auth`. The host link `#/game/ROOM/host/KEY` stores the key and rewrites to `#/game/ROOM/host`, which uses the stored key; without one it is the spectator grid with a "host key missing on this device" notice. The share dialog's "Open host view" opens `#/game/ROOM/host`. (Earlier mitigation in `3cc9b9a`: "Vain sinä näet nimet / Only you see the names" in the host's header.) Tests: `competitionRoute` in `competition.test.mjs`, `parseRoute` and the share links in `BuildGameTest.elm`, the missing-key notice in `CompetitionTest.elm`. |
| S2-4 | minor | **Projectors side by side switched spotlight builds up to 1 s apart.** The featured seat is computed from `nowMillis`, which only moved on the 1 s `CompetitionTick`, and each tab's tick has its own phase. | `Main.subscriptions` | **fixed** in `3cc9b9a`. The tick is 250 ms while a spotlight is shown (only in presentation, so participants aren't affected). The remaining spread is the one-way latency in the clock offset plus ≤ 250 ms. `competitionTick` is state-based (not edge-triggered), so a finer tick is safe. Not unit-tested (it is a subscription); e2e "pin shown on both spectators" passes. |
| S2-5 | minor (a11y) | The remote's featured-build label wasn't announced when next/previous changed it, and the bottom sheet could only be closed from the header button. | `stageRemote` | **fixed** in `3cc9b9a`: `aria-live="polite"` on `spotlight-current`; a close button with an accessible name; the label sits above previous/next, so they don't wrap around it on a phone. Test in `CompetitionTest.elm`. |
| S2-6 | note | Server `hostAuth` writes `{...att, host: true}` with the attachment read **before** `await sha256Hex`. Frames that arrived during the await have their budget update overwritten, so a few extra frames get through. This is older than stage 2, not a privacy issue (role and seat can't change in that window), and was left as is. | notes `competition-room.ts` `hostAuth` | open (cheap: re-read `this.att(ws)` after the await) |
| S2-7 | note | A spectator tab cached from stage 1 that opens a **hidden** room fails to decode `seat` frames without `name`, so its grid stays empty. That is fail-closed: no leak. Only stage-2 share dialogs create hidden rooms; stage-1 clients still create shown rooms and keep working. | `BuildGame` stage-1 `seat` decoder | accepted |
| S2-8 | note | A pinned seat that has no build yet shows an empty scene. The remote only pins eligible seats (next/previous/pin-current), so this needs a stale pin. Kicking the pinned seat unpins it on the server, and the client falls back to rotation as soon as the seat is gone. | `CompetitionStage.featuredSeat` | accepted |
| S2-9 | note | `prefers-reduced-motion` is read once at start-up, so a change during the session applies after a reload. With reduced motion the camera doesn't turn; the 8/15/30 s build switch is the host's choice and stays. | `main.js` `reducedMotion` flag | accepted |
| S2-10 | note | Checked and correct (privacy): <ul><li>`nameVisible` (host or `namesShown`) is evaluated per socket at send time on every `seat` path (spectate sync, join, model, thumb, online flips via `seatToSpectators`);</li><li>renames while hidden go to hosts only;</li><li>`joined` carries only the participant's own name, and participants never get other seats or `names`;</li><li>`seat_removed`, `counts`, `stage`, `settings` and `welcome` carry no names;</li><li>`names_set` writes meta before the fan-out (never coalesced), sends `names` (full to hosts, `[]` to others) and then `settings`;</li><li>the DO handles one event at a time, and nothing awaits between choosing a serialisation and sending it, so there is no race between `names_set` and an in-flight fan-out. A frame with a name sent before "hide" is dropped by the client on `names{shown:false}`/`settings`, and later frames have no name, which `mergeSeat` doesn't refill;</li><li>`host_ok` is followed by the full `names` (the earlier sync was public); host flags are per socket, so a later non-host socket gets nothing;</li><li>client: the inspector, thumbnail `alt` text, the presentation, the spotlight label and strip (`alt=""`), the lobby, the `.mpd`/contact-sheet labels, and the kick dialog (host only) all go through `seatLabel`/`gridLabel`;</li><li>no toast or console log carries a name; the only name in `localStorage` is the participant's own (`PLAYER_NAME_KEY`).</li></ul> Stage: `stage_set` is host-only and shape-checked, its writes ride the 10 s flush timer (which also keeps the object awake), and it is flushed on `end_now`, host close, participant leave and the alarm. `v` may restart after a crash, and the client applies frames in arrival order. Clients agree on the seat because rotation uses the server clock and the same eligible list (seats with a build, by `anon`). Spotlight cost: the turn runs only while a spotlight is shown (`onAnimationFrameDelta`), and a newer model of the same build reloads at most every 10 s. Switching builds reuses the one canvas. GPU buffers of meshes not drawn for 30 s are deleted by the viewport's `webgl-buffer-cache`, and a canvas dropped on a grid↔spotlight switch has its context released (`data-webgl-release`), so an hour of 8 s rotation stays bounded. i18n: every new string has Fi/En. | — | ok |

Tests after the fixes:
- brick-play `devenv shell -- make test`: fixture check, elm-format and elm-review clean; elm-test **639 passed**; node tests **167 passed**.
- notes/signaling `npm test` at `e0c5aa5` (no server change in this round): unit **63 passed**; competition integration **247 checks passed**; phase 2 **49 passed**.
- The fixtures are untouched.

e2e: `wrangler dev` from notes `e0c5aa5`, `make dev WATCH_PORT=5175` from the brick-play worktree at `3cc9b9a`. `competition-e2e.py`: **49/49**.
- New check: the phone host header is compact (≤ 2 rows, export in the "more" menu).
- The host's first wait is now 8 s, because a cold Vite compile sometimes hadn't loaded the board after 4 s.

Only `12-host-remote-phone.png` was refreshed.
