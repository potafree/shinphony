# formal/push — TLA+ model of push delivery (iter-20261126-verify-kit W2)

A model checker tries every order of a few events in a small scope; tests try the orders someone wrote. This
directory models the Hook → relay → phone path in three small TLA+ modules and checks three invariants from
the internal `state_invariants_20261117.md` specification and the findings that
introduced them. Each invariant is shown failing on a variant that removes its guard.

| module | invariant | source |
|---|---|---|
| `Presence.tla` | **F1** a viewed pane gets no audible banner, the event still goes (silent), and a pane the phone is not viewing (the first event after leaving) is audible | iter-20261121-viewing-stale F1, ShinphonyHook PR #19 |
| `LiveActivity.tla` | **F5** a session lifecycle event (`session_started`, `session_ended`) never takes the Live Activity | iter-20261119-1830-trace-findings F2/F5 |
| `TapTabs.tla` | **D13** one tab per pane after any sequence of taps | state invariants D13 (tap-backlog B2/B6) |
| `RexStatus.tla` | **K1** at most one delivered event per (Rex block, transition) across our agent hook and Rex Program Status | iter-20261126-rex plan, "K1 de-duplication rules" |
| `HomeInventory.tla` | **A1/A2/A8** newest input wins, **A5**, **A6**, **A7**, **A9**, and no Face ID from the Home entry read | iter-20261126-home-truth (state invariants §A) |
| `PairingRetire.tla` | **R1** nothing goes to a pairing after the user's retire answers, **R2** the other pairings still get every event, **R3** a request naming an unknown profile moves nothing | iter-20261130-pairing-replace (ShinphonyHook `pairings --stdin` / `--retire-profile`) |

The three modules share no state that these invariants depend on, so each is checked alone; together they would
multiply the state space without adding orders that matter here. One action in a model is one step in the code that
runs without an `await` (App), under one lock (Hook `profileMu`), or in one request (relay Durable Object). Each
action's comment names the function it stands for.

## Results

Last run: 2026-11-26, `tla2tools.jar` 1.8.0 (build 2026.11.26), Temurin 21, `-workers 1`, `nice -n 10`; all 18
model checks and the 22 trace checks ("Trace check" below) in about 30 s.

| config | expected | result | distinct states |
|---|---|---|---|
| `Presence` | pass | pass | 442,502 |
| `Presence_clear_lost` (env: the `active:false` send can be lost) | pass (F1a, F1b, bounded F1c) | pass | 1,858,252 |
| `Presence_clear_lost_cost` | F1c fails: cost of a lost leave | `F1_AudibleWhenNotViewing` | 1,971 |
| `Presence_broken_no_lease_check` (`CheckLease = FALSE`) | F1a fails | `F1_NoBannerWhileViewing` | 669 |
| `Presence_broken_drop_when_viewing` (`SilentNotDrop = FALSE`, before PR #19) | F1b fails | `F1_EventStillGoes` | 198 |
| `Presence_broken_no_inactive` (`SendInactive = FALSE`) | F1c fails | `F1_AudibleWhenNotViewing` | 1,967 |
| `LiveActivity` (with `NoRewind`, private events) | pass | pass | 299,233 |
| `LiveActivity_broken_no_lifecycle_guard` | F5 fails | `F5_LifecycleNeverTakes` | 3,012 |
| `LiveActivity_broken_no_at_guard` | rewind | `NoRewind` | 19,497 |
| `TapTabs` (one tmux pane, one hc pane, one Hook binary) | pass | pass | 10,209 |
| `TapTabs_hook_update_hc` | pass | pass | 4,952 |
| `TapTabs_hook_update_tmux` | pass (finding 1 fixed, iter-20261126-d13-trace) | pass | 4,152 |
| `TapTabs_broken_hc_no_pane_dedupe` (`PaneDedupe = FALSE`) | D13 fails | `D13_OneTabPerPane` | 211 |
| `TapTabs_broken_tmux_no_pane_dedupe` (`TmuxPaneDedupe = FALSE`, the code before the fix, one binary) | D13 fails | `D13_OneTabPerPane` | 141 |

K1 (iter-20261126-rex, 2026-11-26; Blocks {b1, b2}, our agent in b1, 3 transitions, 1 repeat, 1 re-subscribe,
1 agent `session_end`):

| config | expected | result | distinct states |
|---|---|---|---|
| `RexStatus` (`HookFirst`: our hook's first event of a block reaches the Hook before Rex's) | pass | pass | 34,146 |
| `RexStatus_rex_first` (`HookFirst = FALSE`: Rex first, also after a `session_end`) | pass (finding 4 fixed) | pass | 37,503 |
| `RexStatus_rex_first_agent_app_only` (`HookFirst = FALSE`, `Owner = FALSE`: the agent-app rule alone) | pass | pass | 37,503 |
| `RexStatus_broken_no_agent_app` (`HookFirst = FALSE`, `AgentApp = FALSE`: the code before the fix, finding 4) | K1 fails | `K1_OnePerTransition` | 32 |
| `RexStatus_broken_no_owner` (rule 1 removed: `Owner = FALSE`, `AgentApp = FALSE`) | K1 fails | `K1_OnePerTransition` | 25 |
| `RexStatus_broken_no_transitions_only` (rule 2 removed) | K1 fails | `K1_OnePerTransition` | 133 |

Rule 1 has two parts: `AgentApp` (a Rex record whose app/effective_app is an agent our hooks cover is never
delivered, from the first record; Rex's record in an agent block names the agent) and `Owner` (a block with an open
agent-hook session shadows any Rex status). `SessionEnd` deletes the owner row, so without `AgentApp` the race of
finding 4 comes back after every `session_end`.

Rule 3 (stable ids) is a second line: with rule 2 in place a replayed record is dropped before its id matters;
without rule 2 the relay still refuses a replay (same `updated_at`, same id), and K1 fails on a repeated state with a
new `updated_at`, which only rule 2 stops. Rex's notes are FIFO per block (one subscription stream); our hook's
events are FIFO per block; the two sources interleave freely (except under `HookFirst`).

### Counterexamples, in the code's words

- **F1a, `CheckLease = FALSE`.** The phone opens pane p1 and its presence reaches the Hook (`hc-presence`
  `active:true`). A Claude question on p1 is queued; `queue.attempt` sends it without `activelyViewing`; the relay
  alerts the Live Activity; the phone rings for the pane it is showing.
- **F1b, `SilentNotDrop = FALSE`.** The phone views p1; a silent `task_started` of p1 is queued; `queue.attempt`
  finds the lease and drops the row (`deliver.actively_viewing`, the code before PR #19). The phone's row, Live
  Activity and B10 clearing never learn the pane moved on — the TF 179 "Needs you · answer" report.
- **F1c, `SendInactive = FALSE`.** The phone views p1, registers, leaves (Home). No `active:false` reaches the Hook.
  A question on p1 is queued and sent while the lease still has time: it goes silent, though nobody is looking.
- **F5, lifecycle guard removed.** `session_started` of s1 is made; the relay auto-starts the activity
  (`maybeAutoStart`: `shown_session` NULL); then the `session_started` arrives and, without
  `AND shown_session=?`, becomes `latest_event_id`: the activity shows an idle session nobody asked about
  (generator bundles `gen-0005-session-started-takes-live-activity`, `gen-0011-session-ended-takes-live-activity`).
- **NoRewind, `at` guard removed.** Two `task_started` of s1 (at 1, at 2); the activity starts; the event at 2
  arrives, then the retry at 1 takes the activity back to the older state.
- **D13, `TmuxPaneDedupe = FALSE` (tmux, the code before iter-20261126-d13-trace).** A question on `work` is
  tapped and opens a tab; the tab goes down; a second question of `work` is tapped. No `pending` or
  `disconnected` match (another event), and `openRemoteTerminalTab` cannot match by identity: a tmux notification
  target has no server pid, so its identity is `tmux:work:<event>`. A second tab, with or without a Hook update.
- **D13, `PaneDedupe = FALSE` (hc).** Two events of hc pane t7 are tapped while the host cannot be reached
  (`resolved` null, the hint has no identity). The first opens a tab; the second matches no tab by event, and
  `openRemoteTerminalTab` cannot match by identity (none yet): a second tab on t7 (the tap-backlog round 02 bug).

## Pairing retire (iter-20261130-pairing-replace)

`PairingRetire.tla`: one Hook with pairings a, b, c (credential files), three events, one worker, a relay that takes
everything, and up to two user retire requests (`POST /v1/pairings` with `retireProfiles`, any non-empty subset of
the pairings and one unknown profile `g`). Enqueue lists the credential files, then inserts one pending row each (a
retire can fall in between); the worker picks a pending row without a lock (`queue.next`, `reserve`), then under
`profileMu` loads the credential (`deliver`: a moved file is `credential_unavailable`, the row fails) and sends.
A user retire is F1b's retire by hand: as after F1b, nothing is delivered to the pairing afterwards (R1).

Last run: 2026-11-30, `-workers 1`, `nice -n 10`, the 5 configs in a few seconds.

| config | expected | result | distinct states |
|---|---|---|---|
| `PairingRetire` (the code on ShinphonyHook pairing-status) | pass | pass | 292,830 |
| `PairingRetire_broken_no_lock` (`RetireUnderLock = FALSE`: a retire outside `profileMu`, e.g. the CLI while the service sends) | R1 fails | `R1_NothingAfterRetire` | 945 |
| `PairingRetire_broken_cred_at_pick` (`CredAtSend = FALSE`: the credential read when the row was picked is used) | R1 fails | `R1_NothingAfterRetire` | 950 |
| `PairingRetire_broken_drop_all` (`DropOwnOnly = FALSE`: the retire fails every pending row) | R2 fails | `R2_OthersStillDeliver` | 1,447 |
| `PairingRetire_broken_no_validate` (`ValidateFirst = FALSE`: retire profile by profile, fail at the unknown one) | R3 fails | `R3_AllOrNothing` | 9 |

- **R1, `RetireUnderLock = FALSE`.** The worker picks a's row and loads a's credential; the user's retire of a moves
  the file and answers; the worker's send still goes to the relay. Why the JSON forms go through the service (its
  delivery lock) and the CLI does the retire itself only when no service runs.
- **R1, `CredAtSend = FALSE`.** The worker picks a's row; the retire fails it and moves the file; the worker sends with
  the credential it read before. `deliver` reads the credential inside `send`, under the lock.
- **R2, `DropOwnOnly = FALSE`.** The retire of a also fails b's pending row: b never gets that event.
- **R3, `ValidateFirst = FALSE`.** `retireProfiles: [a, g]` moves a, then answers `unknown_profile`: the App shows an
  error for a request that half happened.

Pending rows of the retired pairing are failed by the retire (`pairing_retired`), and a row inserted by an enqueue
that listed the pairing before the retire fails at send (`credential_unavailable`): neither is delivered. F1b's
automatic retire (401 runs) is left out here: it happens inside `queue.attempt`, under the same lock.

## Home inventory (iter-20261126-home-truth)

`HomeInventory.tla`: one host's Home rows, merged from the live read over SSH, the relay snapshot and tapped pushes
that arrive in any order (`AgentInventoryStore.setLive`, `setRemote`, `recordPush`, `viewFor`), the host removed
(`_deleteServer`), a failed read, a stale relay base, and the new **EntryRead**: one SSH read per host when Home
opens or the app resumes, skipped for a host whose connect would prompt. One conversation, states working/asks/none,
clock 0..3, relay base stale after 2 ticks, 2 reads, 1 snapshot, 2 pushes; host and phone share one clock and every
host change takes a tick (two documents of one tick say the same thing).

`A1_NewestWins` states A1, A2 and A8 together: what Home shows of a conversation is what the newest input the app
received says (newest by the times the app has: `generatedAt`, a push's `since`; a tie goes push > live > relay,
and within one tick a Needs you push never replaces a settled one), whatever order they arrived in.

Last run: 2026-11-26, `-workers 1`, `nice -n 10`, the 15 configs in about 60 s.

| config | expected | result | distinct states |
|---|---|---|---|
| `HomeInventory` (EntryRead, the step-2 rules) | pass | pass | 956,640 |
| `HomeInventory_no_entry` (the merge without EntryRead) | pass | pass | 637,760 |
| `HomeInventory_no_lag` (a push carries its event time; invariant by event time) | pass | pass | 702,900 |
| `HomeInventory_lag_cost` (a push carries its delivery date; invariant by event time) | finding 2 | `A1_NewestWins` | 2,156 |
| `HomeInventory_lag_bounded` (as `lag_cost`; `LagEndsAtNextRead`: once a read generated after every tapped push has landed, Home shows the host's newest state) | pass (with `PushSinceGuard = FALSE` it fails: not vacuous) | pass | 560,688 |
| `HomeInventory_before_fix` (`ClearOnRemove`, `DropRemoved` FALSE: the code today) | finding 1 | `A6_RemovedKeepsNothing` | 198 |
| `HomeInventory_broken_no_tombstone` (`DropRemoved = FALSE`) | A6 fails | `A6_RemovedKeepsNothing` | 248 |
| `HomeInventory_broken_no_fresher` (`Fresher = FALSE`: live wins whenever there is one) | A1 fails | `A1_NewestWins` | 11,837 |
| `HomeInventory_broken_no_live_older_guard` (`setLive` takes an older read) | A1 fails | `A1_NewestWins` | 31,496 |
| `HomeInventory_broken_no_push_since_guard` (a push older than the base still overlays) | A2 fails | `A1_NewestWins` | 3,121 |
| `HomeInventory_broken_no_push_monotonic` (`recordPush` takes an older push) | A8 fails | `A1_NewestWins` | 769 |
| `HomeInventory_broken_no_join` (a push and the base row of its pane are two rows) | A7 fails | `A7_OneRow` | 828 |
| `HomeInventory_broken_no_stale_guard` (a stale relay base shows rows) | A5 fails | `A5_StaleShowsNothing` | 927 |
| `HomeInventory_broken_fail_clears` (a failed read taken as an empty one) | A9 fails | `A9_FailChangesNothing` | 3,707 |
| `HomeInventory_broken_entry_prompts` (`CheckPrompt = FALSE`) | fails | `NoPromptFromEntry` | 94 |

**Findings.**

1. **A6: a removed host keeps its rows in the store (fix in step 2).** `_deleteServer` never touches
   `agentInventory`; `retainHosts` drops the host only at the next launch. Home does not show it (Home lists
   `servers`), but `sessionNews` still yields it to the B10 sweep, and a read, a relay pass or a tap already in
   flight when the host is removed lands after it (`HomeInventory_broken_no_tombstone`: a relay pass that read the
   host refs before the removal calls `setRemote` after it; `_private` still names the host until the next pass).
   Rule: removing a host clears it and remembers the removal; `setLive`, `setRemote` and `recordPush` drop input
   for a removed host. EntryRead makes the late answer likelier (it reads hosts with no tab), so it needs this rule.
2. **A push's time is its delivery date (known cost, now stated).** `HomeInventory_lag_cost`: the agent asks at
   t1 and the question is answered at t2; the relay snapshot (or a read) of t2 says Working; the question's banner,
   tapped at t2, carries `at` = its delivery date (t2, `AppDelegate` `deliveredAt`), which is not older than the snapshot,
   so A2 overlays it and the row says Needs you again until the next read. The app has no event time for a
   notification tap. Bounded by the next read (`HomeInventory_lag_bounded`): the tap opens or attaches a tab on its
   host (`TapConnects`: `PushTap` leaves the host connected), so the tree polls it (`TreePoll` is enabled while Home
   shows), and once a read generated after the tap lands, `LagEndsAtNextRead` holds. Astra decision 2026-11-26: the
   entry read keeps its 30 s pacing after a tap; no bypass.
3. **EntryRead needs, besides A6:** the prompt check (`connectWouldPrompt`, and the read inside
   `BiometricGate.windowOnly`, so a window that closes between the check and the key read fails instead of
   prompting); its answer goes through `setLive` (the older-read guard, against a tree poll answering later); a
   failure calls nothing (A9). Cancelling on Home close only stops reads not yet started: an answer already in flight
   is a real read and may land (the model lets it; every invariant holds).

**Model actions and code.** `HostSet`, `Tick`, `Publish`: the host and its Hook (`Publish` = the sealed inventory to
the relay). `TreePoll`: `ConversationTreeController.refresh`/`_poll` (Home visible, a connected machine). `EntryRead`:
the step-2 entry read. `LiveArrive`: `onInventory` → `setLive`. `LiveFail`: `_poll`'s failure path. `RelayArrive`:
`AgentRemoteSync._pass` → `setRemote`. `PushTap`: `executePushTap` → `recordAgentPush` → `recordPush` (a host the app
no longer has records nothing). `HostRemoved`: `_deleteServer`. `HomeOpen` / `HomeClose`: `_syncTreeVisibility`,
`didChangeAppLifecycleState`. `Toggle`: a tab connects or drops; the Face ID window opens or closes.
Left out: B-rules (gone, TTL, blind pushes), session_ended, clock skew between host and phone (A2 compares the
phone's delivery date with the host's `generatedAt`), more than one host (hosts share nothing in the store).

## Findings (reported, not fixed)

1. **D13 on tmux (fixed in iter-20261126-d13-trace).** First reported as "across a Hook update" (the `foreign`
   branch). The App test showed it wider: the model had taken `openRemoteTerminalTab`'s identity match to be the
   pane, but a tmux notification target's identity carries the event (`legacyIdentity`), so any second routed
   question of a pane whose tab was down opened a second tab, binary or not. The model now states that identity
   (`same` needs `evt = t`). The fix (`_tabOnTmuxPane`): the tab on the route's tmux session is the tap's tab; a
   down one takes the route and attaches through the verified attach-event (`_restartOnRoute`), a connected one
   (it came up during the open's awaits, a second counterexample TLC found after the first fix) is focused as
   decide's `front_route` would. Tests: `tap_backlog_test` "D13 one tab per tmux pane",
   `notification_tab_reuse_test` "D13: …".
2. **A lost `active:false` silences the next banner for up to one lease (known cost, now stated).**
   `Presence_clear_lost_cost`: `clear()` is best effort ("lease expires independently"). When the app is
   suspended or the SSH channel dies before the send, the Hook keeps the lease for up to 20 s and sends that pane's
   next banner silent. Bounded: `F1_AudibleAfterLeaseBound` holds (audible once the lease runs out). tmux is partly
   protected (`activelyViewing` also needs a tmux client on the pane); hc relies on the lease alone. Worth a line in
   the invariants doc as the cost of F1; no fix proposed.
3. **Entry window (by design).** The UI shows a pane before its presence round trip completes; an event sent in that
   window still rings. F1a is therefore stated for a *registered* view. Not a bug; noted so nobody "fixes" the model.

4. **K1: Rex's first status of an agent block can race our hook (fixed, ShinphonyHook PR #24 `40d61f9`).**
   `RexStatus_broken_no_agent_app` (was `RexStatus_rex_first` before the fix):
   Claude starts in block b1; Rex's skill hook and ours both fire on the prompt. Rex's `working` reaches the Hook
   first, `rexOwned(b1)` is false (no `rex_owners` row yet), so it is delivered as `task_started`; then our hook's
   `task_started` for the same turn is delivered too: two events for (b1, working). Once the block is owned, later
   transitions are fine; the race repeats at the first event after a `session_end` clears the owner. Both are
   silent `task_started` pushes today, so the cost is a duplicate row update, not a second banner; a first
   transition that is `blocked` (a question as the first hook event) would be a double banner. Fix (`AgentApp`):
   a Rex record whose app/effective_app is an agent our hooks cover is always `rex.status_shadowed`; Rex status is
   delivered only for non-agent programs. The bundle `rex-status-claude-and-build` now has Rex first (`app: claude`,
   shadowed before our hook's prompt).

## Assumptions and bounds

- Bounds: Presence 2 panes, 2 events, lease 2 ticks, clock 0..3; LiveActivity 2 sessions (and events of a
  private pairing, which carry none), 3 events, 2 activity starts; TapTabs 1–2 panes, 3 taps (push or row), 2 Hook binaries.
- One tick = one presence renew (10 s); the lease is 2 ticks (20 s). A renew that is due succeeds (renew < TTL);
  a failing renew while viewing is left out.
- Hook events carry `at` in creation order; the relay may receive them in any order, each once (duplicate ids are
  refused). Old Hooks without `at` are left out.
- Audible = not silent at the relay: a banner either alerts the followed Live Activity or falls back to a banner
  notification (`apnsDelivery`). APNs itself, Focus modes and the phone's sound settings are left out.
- Push taps are serialized (`_handlingPush`); row taps are not. hc opens are serialized per host
  (`_serializeHcNotification`). A tab on a pane counts as the pane's tab whether it attaches directly or is the
  parent of a helper; helper-to-parent routing is left out.

## Left out

Private pairings' sealed routes (the model sees the route the phone opens), `queueActivitySync`'s aggregate
content, the B-rules (rows, Needs you), D1/D2/D7–D10 connection behaviour, the relay rate limits, APNs retries and
410s (an `End` action stands for unfollow/expiry), multiple phones per host, and the Hook's legacy rows without
details.

**Mapping (RexStatus).** Blocks become `"b1"`, `"b2"`, … in order of appearance; `AgentBlocks` are the blocks named
by our hook's inputs (`source.rexBlock`) and the blocks of `rex` records whose `app` is an agent our hooks cover
(`REX_AGENT_APPS`, the Hook's `rexHookedAgents`). `HookFirst` is FALSE when such a record comes before our hook's
first input of its block; `AgentApp = TRUE`, `MaxSessionEnds = 0` (a `session_end` input is unmappable).

| record | step |
|---|---|
| hook `input` with `source.rexBlock` | `advance` (when its kind is a new state: prompt/tool → working, question/permission → blocked, stop → done), then `agent` |
| hook `rex` `rex.status` / `rex.status_shadowed` / `rex.status_repeated` | `advance` when the state is new for the block; `repeat` when Rex already reported this state (no queued note); then `rex` with `sent` pinned (`rex.status` = delivered) |

| bundle | model | result |
|---|---|---|
| `rex-status-claude-and-build` | faithful | pass |
| same | `AgentApp = FALSE` | deadlock at step 2: Rex's first `working` of Claude's block (before our hook) would be delivered; the run shadowed it |
| same | `TransitionsOnly = FALSE` | deadlock at step 12: the build's repeated `blocked` would be delivered; the run skipped it |

## How to run

```sh
# TLC jar (not checked in): set TLA_JAR to your local tla2tools.jar (Java 11+).
TLC_OUT=/tmp/tlc-formal-push formal/push/run.sh            # all checks
TLC_OUT=/tmp/tlc-formal-push formal/push/run.sh TapTabs    # one module's configs
TLC_OUT=/tmp/tlc-formal-push formal/push/run.sh TraceCheck # the trace checks
```

`checks.tsv` lists each config and the expected result (`pass`, the invariant TLC must report violated, or for
trace checks `deadlock` / `unmappable`); the
script exits non-zero on any other result and prints the log path. Configs are in `cfg/`. TLC state and logs stay
under `TLC_OUT`, outside the repo.

## Covered code (last checked against)

ShinphonyHook `4c1b306` (main): `presence.go`, `hc_presence.go`, `pairing_health.go` (`queue.attempt`),
`delivery.go`, `server/relay-core.mjs` (`/v1/events`, `apnsDelivery`), `server/live-activity.mjs`
(`showOnActivity`, `maybeAutoStart`, `queueActivitySync`).
ShinphonyHook `40d61f9` (main) for K1: `rex_status.go` (`rexStatus`, `rexHookedAgent`, `rexOwned`, `rex_owners`, `rex_status`,
`eventID("rex-status", …)`).
ShinphonyApp `da138c3` (main): `lib/src/notification_presence.dart`, `lib/app/workspace_page.dart` (presence
timer and clear), `lib/app/app_shell.dart` (`_handlePushTap`), `lib/src/push_tap_execution.dart`,
`lib/src/task_push_route.dart` (`decideTaskTap`, `taskTabOnRoutePane`), `lib/src/agent_open.dart`,
`lib/src/app_controller.dart` (`openNotificationTerminalTab`, `_tabOnTmuxPane`, `_restartOnRoute`,
`_openHcNotification`, `openRemoteTerminalTab`); TapTabs re-read after iter-20261126-d13-trace.
ShinphonyHook `ed37646` (branch pairing-status) for R: `pairings_phone.go` (`answerPairings`, `retireByUser`,
POST /v1/pairings), `queue.go` (`next`, `reserve`, `finish`), `pairing_health.go` (`queue.attempt`), `delivery.go`
(`deliver`, `loadCredential`), `internal/notifier/retire.go` (`Retire`).
A change to any of these is a reason to re-read the matching action and rerun `run.sh`.

## Trace check

A recorded trace-v1 bundle (`fixtures/replay/*.json`, schema
`fixtures/replay/schema/trace-v1.md`) is replayed as one behaviour of a model: a field run that the
model forbids is caught, and so is a model that forbids a real run. `LiveActivity` (iter-20261126-d13-trace W4),
`TapTabs` and `Presence` (iter-20261126-mt-trace2, after the trace-v1 additions below shipped in ShinphonyHook
PR #21).

**Method.** `tool/trace_to_tla.py BUNDLE OUT_DIR [--module M] [--set NAME=VALUE]` turns a bundle into a module
`TC_<bundle>.tla` that extends `TraceCheck_<M>.tla` (`LiveActivity` by default) and defines the trace as a sequence of steps, plus its
`.cfg`. Each `TraceCheck_<M>` adds a cursor `k`; each step pins the action and its arguments, and
`TraceNext == k < Len(Trace) /\ Take(Trace[k+1]) /\ k' = k + 1`. TLC runs with deadlock checking on, so:

- **pass**: the model takes every step and the invariants hold at each one;
- **deadlock**: the model cannot take a step; `run.sh` prints it ("the model cannot take step 10: …");
- **an invariant**: the run is possible but breaks it.

`checks.tsv` rows with module `TraceCheck_<Module>` name a bundle (looked up in `replay/` and `replay/app/`),
optionally `~NAME=VALUE` to change a model constant; generated files stay under `TLC_OUT/trace`. Converter tests:
`cd tool && python3 -m unittest test_trace_to_tla`.

**Mapping (LiveActivity).** Ids become small model values per bundle: session keys `"s1", "s2", …` in order of
appearance, events `1..n` in the order the Hook made them (`at` order; the converter refuses a bundle where they
disagree).

| record | step |
|---|---|
| `world.app.liveActivity` (the followed host) | `start` (`Start`: the follow's row, nothing shown) |
| hook `input` of an event with a push to the followed host | `make` (`Make(session, cat)`); the session is `None` for a `private` pairing (the relay sees none), the category one of the model's three turns or a lifecycle category |
| relay `accept` of the followed host, not `duplicate` | `intake` (`Intake(e)`). A relay that answers `took`/`kept` (any of them in the bundle): `live` pinned on every intake: `took` (the activity now shows `e`), `kept` (unchanged), `older_event` (`Older(e)`), `none` (no activity row). Older relays: `older` = `data.live = "older_event"` pinned to `Older(e)` |
| hook `deliver` of the followed host whose answer was lost (`network_unavailable`, `invalid_response`), when a later attempt came back `duplicate` and no attempt was accepted fresh | `intake` at that send (the relay took it then), `live` left free |
| hook `deliver` `accepted` of the followed host, in bundles without relay records | `intake`, `older` left free |
| `expect.liveActivity[i]` | `shows`, after the records of input `i`: the activity shows the event of input `shows` (`latestAt`), or nothing (`-1`) |

Old exports redact `data.host` to `example-host`; the converter then names the pairing by its kind when only one
pairing has it, and a relay record by the `deliver` record before it. Events without `data.at` (Hooks before
ShinphonyHook `015339d`) run with `AtGuard = FALSE`: the relay ordered them by arrival.

**Results** (`checks.tsv`, 10 rows):

| bundle | model | result |
|---|---|---|
| `gen-0005-session-started-takes-live-activity` | faithful | pass |
| same | `LifecycleGuard = FALSE` | `F5_LifecycleNeverTakes` |
| `gen-0011-session-ended-takes-live-activity` | faithful | pass |
| same | `LifecycleGuard = FALSE` | `F5_LifecycleNeverTakes` |
| `gen-lessons-0004-after-input-session_start-the-live-activity` | faithful | pass |
| same | `AtGuard = FALSE` | deadlock at step 10: the late retry of event 1 would take the activity, the run shows event 2 |
| `gen-lessons-0006-…`, `app/gen-lessons-0008-…`, `app/gen-resolved-0015-…` | faithful | pass |
| `gen-0001-dead-pairing-not-retired` | — | unmappable: two `plain` pairings, hosts redacted |

A sweep of every bundle with `expect.liveActivity` (23) gave 22 accepted and `gen-0001` unmappable; the rows above
are the ones kept in `checks.tsv` (every distinct shape: no `at`, private, retries, two pairings, relay records).
Sweep of the corpora (iter-20261126-mt-trace2): the 342 gen-lessons-v1 / gen-resolved-v1 bundles that follow a host,
whose relay records now carry `took`/`kept`, all pass. Before the lost-answer row above, 61 of them deadlocked (with
or without `took`/`kept`): a send whose answer was lost and whose retry came back `duplicate` had no `intake`.

**What the trace check found.** `gen-0011` (a `private` pairing) was rejected by the first version of the model:
the relay never lets a lifecycle event without a readable session take the activity
(`showOnActivity`: `if (lifecycle && !details.session) return`), and the model had no such event. Fixed in the
model (`PrivateEvents`, and the rule under `LifecycleGuard`); `LiveActivity` still passes with private events in
the state space, and its broken variants fail as before.

**Mapping (TapTabs).** Panes are the route's hc address or tmux session, as strings; tabs are numbered in the order
their `data.tab.id` first appears.

| record | step |
|---|---|
| hook `route` ok with `binaryChanged: true`, before the event's tap | `hookupdate` (`HookUpdate`) |
| app `tap.*` | `arrive` (`Arrive(pane, src)`): the pane of the event's Hook route; `src` `row` for `tap.row`, else `push` |
| app `decide.front_*` / `decide.session` | `conn` (the pane's tabs down, or the `execute.front` tab up: `Connect` / `Drop` moves) then `decide` (`Decide`, front or open pinned); other decisions: unmappable |
| app `execute.opened` | `open` (`Open`): `new` (a `tab.id` not seen yet) or the tab it reused; hc `resolved` pinned `FALSE` when the tab's next `connect` record, before the next tap, failed for reachability (`socket`, `timeout`, `connect.host_unreachable`): the code resolves through a connected tab or a fresh SSH channel, so a host that cannot be reached is the only evidence; otherwise free |
| a bundle without app records | `expect.taps`: `arrive`, `decide`, `open`, nothing pinned |

**Mapping (Presence).** Hook records only (the App records no presence); hc panes only (a tmux lease names the phone's
tty, not a pane); one tick = 10 s from the bundle's first record.

| record | step |
|---|---|
| `presence.active` | `show`, `register` (`Show`, `Register`); a second `active` without `inactive` first: a lost leave before it |
| `presence.inactive` | `leave` (`Leave`), the lease cleared or kept as `data.cleared` says |
| `presence.expired` of the pane still viewed | a lost leave (`cleared: FALSE`, `ClearMayFail = TRUE`) right after the last register (the phone stopped renewing), then `expired` (no live lease) |
| `deliver.queued` | `make` (`Make(pane, banner)`): the route's pane, banner from `decision.visibility` |
| `deliver.accepted` | `send` (`HookSend`, `push.silent` pinned) and `deliver` (`RelayDeliver`) |

Invariants: F1a, F1b, the bounded F1c, and F1c itself unless the bundle has a lost leave.

**Results (TapTabs, Presence)** (`checks.tsv`, 9 rows):

| bundle | model | result |
|---|---|---|
| `tf172-claude-question-in-subfolder` (Hook export, one tap, `expect.taps`) | faithful | pass; nothing pinned, so no variant can reject it |
| `app/tf172-question-retapped-tab-down` (tf172's Hook half; host unreachable, task_started tapped, tab down, question tapped; App-recorded `tab.id`) | faithful | pass |
| same | `PaneDedupe = FALSE` | deadlock at step 8: the second open must reuse tab 1, the model opens a second tab |
| `presence-viewed-then-left` (ShinphonyHook PR #22: view t7, question sent silent, leave, approval audible) | faithful | pass |
| same | `CheckLease = FALSE` / `SilentNotDrop = FALSE` | deadlock at step 8: the viewed question is sent silent |
| same | `SendInactive = FALSE` | deadlock at step 11: the `active:false` cleared the lease |
| `presence-lease-expired` (view t7, no renew, question 25 s later audible) | faithful | pass |
| same | `LeaseTTL = 4` (a lease longer than 20 s) | deadlock at step 11: `presence.expired` |

## trace-v1 additions (shipped: ShinphonyHook PR #21 and #22, ShinphonyApp iter-20261126-mt-trace2)

As built: presence records carry no profile, and `pane` for hc only; `presence.active` is recorded when a lease
starts, not on renewals; `presence.clear_failed` (App) was not added. The proposal as written:

trace-v1 is a contract with the Hook (`trace_schema_test.go`), so these go in together with the code that writes
them, and `trace-v1.schema.json`, `trace-v1.md` and the App's `TapReason` list change in the same PR. All are
additive: old bundles stay valid, and the converter leaves a missing field free, as it does for `older` today.

1. **Presence (Hook).** New step `presence`, layer `hook`, one record per lease change:
   - ok `presence.active` — a lease set or renewed: `data` `{"kind": "tmux"|"hc", "pane": <window or address>,
     "expires": <ms>}`;
   - ok `presence.inactive` — an `active:false` arrived: `{"kind", "pane"}`;
   - ok `presence.expired` — a lease ran out, noticed at the next `activelyViewing` check: `{"kind", "pane"}`.
   App: a `notify`-like record when `clear()` fails, `presence.clear_failed` (fail, `data.cause`).
   Maps to `Presence`'s `Register`, `Leave`, `Tick`; the lost-`active:false` cost (finding 2) becomes visible.
2. **The relay's Live Activity decision on every accept (Hook, from the relay's answer).** `data.live` on every
   relay `accept`: `took` (the event is now `latest_event_id`), `kept` (the activity stayed on another event:
   lifecycle of another session, or no session), `older_event` (as today), absent when no activity is followed.
   Needs the relay to answer `live` for `took` and `kept` too. Then every `intake` pins the activity, not only the
   observed `expect.liveActivity` of generated bundles: field exports become checkable.
3. **The tab in `execute.opened` (App).** `data.tab.id`: an App-local counter per tab (not personal), next to the
   existing `data.tab.name`; also on `shown.tab_focused`. Maps `Open(t)` to "new tab" or "tab i", which is the
   whole of D13.
4. **The Hook binary of an event (Hook).** `data.binaryChanged: bool` on hook `route` ok: whether this binary differs
   from the one that made the previous routed event of the same pane (the binary itself stays redacted). Maps
   `HookUpdate` between two taps (finding 1).

With 3 and 4, `TraceCheck_TapTabs` follows the same pattern: `tap.*` → `Arrive`, `decide.front_*` /
`decide.session` → `Decide` with the connected-tab condition pinned, `execute.opened` → `Open` with the tab pinned,
`connect.*` → `Connect` / `Drop`.
