------------------------------- MODULE TapTabs -------------------------------
(***************************************************************************)
(* D13 (state_invariants_20261117.md): a tap never opens a second tab on a *)
(* pane that already has one, whatever event opened the first.             *)
(*                                                                         *)
(* One host. Each pane is either tmux or hc. A tap carries the event id    *)
(* and the Hook binary that made the event (route context.binary). Taps    *)
(* come from notifications / Live Activity (push: serialized by the shell) *)
(* and from Agents rows (row: not serialized with push taps).              *)
(*                                                                         *)
(* Code (checked against ShinphonyApp da138c3):                            *)
(*   lib/app/app_shell.dart  _handlePushTap (_handlingPush: one at a time) *)
(*   lib/src/push_tap_execution.dart  executePushTap, openHostTabsFor      *)
(*   lib/src/task_push_route.dart  decideTaskTap, taskTabOnRoutePane       *)
(*   lib/src/agent_open.dart  row taps                                     *)
(*   lib/src/app_controller.dart  openNotificationTerminalTab,             *)
(*        _openNotificationTerminalTab (tmux: pending, disconnected,       *)
(*        _tabOnTmuxPane, openRemoteTerminalTab),                          *)
(*        _serializeHcNotification,                                        *)
(*        _openHcNotification (onAddress, existing), openRemoteTerminalTab *)
(*        (sameIdentity dedupe)                                            *)
(***************************************************************************)
EXTENDS Integers, Sequences, FiniteSets

CONSTANTS
    TmuxPanes,     \* tmux panes of the host
    HcPanes,       \* hc terminals of the host
    MaxTaps,       \* taps explored (each a new event)
    Binaries,      \* number of Hook binaries one run may see
    \* Guards of the real code. TRUE is the code as it is.
    PaneDedupe,    \* hc: a tab on the route's terminal address is the tap's tab (onAddress, D13 round 02)
    TmuxPaneDedupe, \* tmux: a tab on the route's session is the tap's tab (_tabOnTmuxPane);
                    \* FALSE is the code before iter-20261126-d13-trace (the `foreign` branch)
    \* Environment.
    HookUpdates    \* the Hook binary may change between two events (Hook auto-update)

Panes == TmuxPanes \cup HcPanes
ASSUME TmuxPanes \cap HcPanes = {} /\ Binaries \in Nat \ {0}
ASSUME PaneDedupe \in BOOLEAN /\ TmuxPaneDedupe \in BOOLEAN /\ HookUpdates \in BOOLEAN

VARIABLES
    tabs,      \* sequence of tabs: [pane, connected, idKnown, evt, bin, lastEvt, lastBin]
    taps,      \* sequence of taps: [pane, bin, src, phase]; a tap's index is its event
    pushBusy,  \* app_shell _handlingPush
    hook       \* index of the Hook binary in use

vars == <<tabs, taps, pushBusy, hook>>

Init ==
    /\ tabs = << >>
    /\ taps = << >>
    /\ pushBusy = FALSE
    /\ hook = 1

TabsOn(p) == {i \in DOMAIN tabs : tabs[i].pane = p}
Connected(p) == {i \in TabsOn(p) : tabs[i].connected}

(* An event arrives as a tap: a banner / Live Activity (push) or an Agents *)
(* row (row). The event was made by the Hook binary in use.               *)
Arrive(p, src) ==
    /\ Len(taps) < MaxTaps
    /\ taps' = Append(taps, [pane |-> p, bin |-> hook, src |-> src, phase |-> "new"])
    /\ UNCHANGED <<tabs, pushBusy, hook>>

(* decideTaskTap over openHostTabsFor: only connected tabs count; a tab on *)
(* the route's pane comes forward (decide.front_route) and execution       *)
(* focuses it in the same synchronous run. Otherwise TapDestination.session*)
(* -> openTappedSession (awaits follow).                                   *)
Decide(t) ==
    /\ taps[t].phase = "new"
    /\ taps[t].src = "push" => ~pushBusy
    /\ IF Connected(taps[t].pane) # {}
         THEN /\ taps' = [taps EXCEPT ![t].phase = "done"]
              /\ UNCHANGED pushBusy
         ELSE /\ taps' = [taps EXCEPT ![t].phase = "open"]
              /\ pushBusy' = (pushBusy \/ taps[t].src = "push")
    /\ UNCHANGED <<tabs, hook>>

NewTab(t, idKnown) ==
    [pane |-> taps[t].pane, connected |-> FALSE, idKnown |-> idKnown,
     evt |-> t, bin |-> taps[t].bin, lastEvt |-> t, lastBin |-> taps[t].bin]

Done(t) ==
    /\ taps' = [taps EXCEPT ![t].phase = "done"]
    /\ pushBusy' = IF taps[t].src = "push" THEN FALSE ELSE pushBusy

(* tmux: _openNotificationTerminalTab after its awaits (registry read, the  *)
(* focus-event sideband over connected tabs). From `pending` to the       *)
(* openRemoteTerminalTab dedupe there is no await: one atomic step.       *)
(* A tmux notification target has no server pid, so its identity is       *)
(* legacyIdentity `tmux:<session>:<event>`: openRemoteTerminalTab matches  *)
(* only a tab still holding this event (evt = t), never the pane alone.   *)
OpenTmux(t) ==
    LET tp == taps[t]
        pending == {i \in DOMAIN tabs : ~tabs[i].connected /\ tabs[i].evt = t /\ tabs[i].bin = tp.bin}
        disc == {i \in DOMAIN tabs : ~tabs[i].connected /\ tabs[i].lastEvt = t /\ tabs[i].lastBin = tp.bin}
        onPane == TabsOn(tp.pane)
        live == Connected(tp.pane)
        foreign == \E i \in TabsOn(tp.pane) : tabs[i].evt = t /\ tabs[i].bin # tp.bin
        same == {i \in TabsOn(tp.pane) : tabs[i].evt = t}
        retarget(i) == [tabs EXCEPT ![i].evt = t, ![i].bin = tp.bin, ![i].lastEvt = t, ![i].lastBin = tp.bin]
    IN
    /\ tabs' =
         IF pending # {} THEN
           LET i == CHOOSE i \in pending : TRUE IN
           [tabs EXCEPT ![i].lastEvt = t, ![i].lastBin = tp.bin]
         ELSE IF disc # {} THEN retarget(CHOOSE i \in disc : TRUE)
         \* _tabOnTmuxPane (TmuxPaneDedupe): a connected tab is focused as it is
         \* (it came up during the awaits); a down one takes the route (_restartOnRoute)
         ELSE IF TmuxPaneDedupe /\ live # {} THEN
           LET i == CHOOSE i \in live : TRUE IN
           [tabs EXCEPT ![i].lastEvt = t, ![i].lastBin = tp.bin]
         ELSE IF TmuxPaneDedupe /\ onPane # {} THEN retarget(CHOOSE i \in onPane : TRUE)
         \* before the fix: a tab with this identity and another binary -> new tab
         ELSE IF ~TmuxPaneDedupe /\ foreign THEN Append(tabs, NewTab(t, TRUE))
         \* openRemoteTerminalTab: sameIdentity -> focus it
         ELSE IF same # {} THEN
           LET i == CHOOSE i \in same : TRUE IN
           [tabs EXCEPT ![i].lastEvt = t, ![i].lastBin = tp.bin]
         ELSE Append(tabs, NewTab(t, TRUE))

(* hc: _serializeHcNotification runs one hc open per host at a time;      *)
(* _openHcNotification resolves the route (the host may not answer:       *)
(* resolved FALSE, the hint has no identity yet), then from `candidates`  *)
(* to openRemoteTerminalTab there is no await: one atomic step.           *)
OpenHc(t, resolved) ==
    LET tp == taps[t]
        onAddress == IF PaneDedupe THEN TabsOn(tp.pane) ELSE {}
        byEvent == {i \in DOMAIN tabs : tabs[i].lastEvt = t \/ tabs[i].evt = t}
        existing == onAddress \cup byEvent
        \* openRemoteTerminalTab: sameHcTerminal needs both identities
        sameIdentity == {i \in TabsOn(tp.pane) : resolved /\ tabs[i].idKnown}
    IN
    /\ tabs' =
         IF existing # {} THEN
           LET i == CHOOSE i \in existing : TRUE IN
           [tabs EXCEPT ![i].evt = t, ![i].bin = tp.bin, ![i].lastEvt = t,
                        ![i].lastBin = tp.bin, ![i].idKnown = (tabs[i].idKnown \/ resolved)]
         ELSE IF sameIdentity # {} THEN
           LET i == CHOOSE i \in sameIdentity : TRUE IN
           [tabs EXCEPT ![i].lastEvt = t, ![i].lastBin = tp.bin]
         ELSE Append(tabs, NewTab(t, resolved))

Open(t) ==
    /\ taps[t].phase = "open"
    /\ \/ /\ taps[t].pane \in TmuxPanes
          /\ OpenTmux(t)
       \/ /\ taps[t].pane \in HcPanes
          /\ \E r \in BOOLEAN : OpenHc(t, r)
    /\ Done(t)
    /\ UNCHANGED hook

(* The tab's connection comes up / goes away (connect, EOF, suspend, a    *)
(* cold start restores tabs not connected).                                *)
Connect(i) ==
    /\ ~tabs[i].connected
    /\ tabs' = [tabs EXCEPT ![i].connected = TRUE]
    /\ UNCHANGED <<taps, pushBusy, hook>>

Drop(i) ==
    /\ tabs[i].connected
    /\ tabs' = [tabs EXCEPT ![i].connected = FALSE]
    /\ UNCHANGED <<taps, pushBusy, hook>>

(* The Hook updates itself (start-update): later events carry a new binary.*)
HookUpdate ==
    /\ HookUpdates
    /\ hook < Binaries
    /\ hook' = hook + 1
    /\ UNCHANGED <<tabs, taps, pushBusy>>

Next ==
    \/ \E p \in Panes, s \in {"push", "row"} : Arrive(p, s)
    \/ \E t \in DOMAIN taps : Decide(t) \/ Open(t)
    \/ \E i \in DOMAIN tabs : Connect(i) \/ Drop(i)
    \/ HookUpdate

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
\* D13: one tab per pane.
D13_OneTabPerPane ==
    \A p \in Panes : Cardinality(TabsOn(p)) <= 1

TypeOK ==
    /\ Len(taps) <= MaxTaps
    /\ Len(tabs) <= MaxTaps
    /\ pushBusy \in BOOLEAN
    /\ hook \in 1..Binaries
=============================================================================
