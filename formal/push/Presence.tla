------------------------------ MODULE Presence ------------------------------
(***************************************************************************)
(* F1 (iter-20261121-viewing-stale): a pane the phone is viewing gets no   *)
(* audible banner; the event still goes, silent; a pane the phone is not   *)
(* viewing gets its banner.                                                *)
(*                                                                         *)
(* One phone, one Hook profile, one relay. Time is abstract ticks; one     *)
(* tick is one presence renew period (App: 10 s), LeaseTTL ticks is the    *)
(* lease (Hook: 20 s).                                                     *)
(*                                                                         *)
(* Code (checked against ShinphonyHook 4c1b306, ShinphonyApp da138c3):     *)
(*   App  lib/src/notification_presence.dart  NotificationPresence.update  *)
(*        lib/app/workspace_page.dart  _updateNotificationPresence, the    *)
(*        10 s _presenceTimer, clear() on leave / not resumed              *)
(*   Hook presence.go  POST /v1/presence, activelyViewing                  *)
(*        hc_presence.go  POST /v1/hc-presence                             *)
(*        pairing_health.go  queue.attempt (viewingSilent at send time)    *)
(*   Relay server/relay-core.mjs  apnsDelivery (banner -> LA alert or      *)
(*        banner notification; silent stays silent)                        *)
(***************************************************************************)
EXTENDS Integers, FiniteSets, TLC

CONSTANTS
    Panes,           \* panes the Hook can route an event to
    None,            \* model value: no pane
    MaxEvents,       \* events the agents make in one run
    LeaseTTL,        \* lease length in ticks (20 s / 10 s renew = 2)
    MaxClock,        \* last tick explored
    \* Guards of the real code. TRUE is the code as it is.
    CheckLease,      \* Hook reads the lease before a send (activelyViewing)
    SendInactive,    \* App sends active:false when it leaves (clear())
    SilentNotDrop,   \* Hook sends a viewed event silent instead of dropping it (F1 fix, PR #19)
    \* Environment.
    ClearMayFail     \* the active:false send can be lost (SSH gone, app suspended first)

ASSUME LeaseTTL \in Nat \ {0} /\ MaxClock \in Nat /\ MaxEvents \in Nat
ASSUME {CheckLease, SendInactive, SilentNotDrop, ClearMayFail} \subseteq BOOLEAN

VARIABLES
    clock,       \* ticks
    viewing,     \* the pane the phone shows in front, or None (App truth)
    registered,  \* the phone's presence for `viewing` has reached the Hook once
    lease,       \* Hook DB row task_presence / hc_presence: [pane, expires] or None
    leftAt,      \* [Panes -> Int]: tick of the last leave of each pane, -1 never
    made,        \* number of events made
    outbox,      \* Hook outbox: events not sent yet
    relayQ,      \* relay queue: events accepted, not delivered to APNs yet
    last         \* the last event that reached the phone (or was dropped), with the
                 \* facts at its decision; every event is checked when it is `last`

vars == <<clock, viewing, registered, lease, leftAt, made, outbox, relayQ, last>>

Event == [id : 1..MaxEvents, pane : Panes, banner : BOOLEAN]

Init ==
    /\ clock = 0
    /\ viewing = None
    /\ registered = FALSE
    /\ lease = None
    /\ leftAt = [p \in Panes |-> -1]
    /\ made = 0
    /\ outbox = {}
    /\ relayQ = {}
    /\ last = [id |-> 0, pane |-> None, banner |-> FALSE, viewedRegistered |-> FALSE,
                notViewing |-> TRUE, leaseLeftover |-> FALSE, delivered |-> TRUE, audible |-> FALSE]

LeaseLive(p) == lease # None /\ lease.pane = p /\ lease.expires > clock

(* workspace_page.dart: a tab comes to the front (tap, tab switch, resume). *)
(* The UI shows it before the presence round trip finishes.                *)
Show(p) ==
    /\ viewing = None
    /\ viewing' = p
    /\ registered' = FALSE
    /\ UNCHANGED <<clock, lease, leftAt, made, outbox, relayQ, last>>

(* NotificationPresence.update(active: true) -> _send(true) -> Hook        *)
(* INSERT ... ON CONFLICT(profile) DO UPDATE: one lease per profile.       *)
Register ==
    /\ viewing # None
    /\ ~registered
    /\ registered' = TRUE
    /\ lease' = [pane |-> viewing, expires |-> clock + LeaseTTL]
    /\ UNCHANGED <<clock, viewing, leftAt, made, outbox, relayQ, last>>

(* workspace_page.dart: lifecycle not resumed, or the workspace hidden ->   *)
(* clear() -> _send(false) -> Hook DELETE ... WHERE profile AND tty/target. *)
(* The send is best effort ("lease expires independently").                 *)
Leave ==
    /\ viewing # None
    /\ viewing' = None
    /\ registered' = FALSE
    /\ leftAt' = [leftAt EXCEPT ![viewing] = clock]
    /\ \/ /\ SendInactive
          /\ lease' = IF lease # None /\ lease.pane = viewing THEN None ELSE lease
       \/ /\ ~SendInactive \/ ClearMayFail
          /\ UNCHANGED lease
    /\ UNCHANGED <<clock, made, outbox, relayQ, last>>

(* One renew period. The 10 s timer renews a registered lease (assumption: *)
(* a renew that is due succeeds; renew < TTL, so a viewed lease never      *)
(* lapses while the phone views the pane).                                 *)
Tick ==
    /\ clock < MaxClock
    /\ clock' = clock + 1
    /\ lease' = IF viewing # None /\ registered
                  THEN [pane |-> viewing, expires |-> clock + 1 + LeaseTTL]
                  ELSE lease
    /\ UNCHANGED <<viewing, registered, leftAt, made, outbox, relayQ, last>>

(* An agent event queued in the Hook outbox (agent_events_handler.go).     *)
(* banner: its decided visibility (decision.visibility) is banner.         *)
Make(p, b) ==
    /\ made < MaxEvents
    /\ made' = made + 1
    /\ outbox' = outbox \cup {[id |-> made + 1, pane |-> p, banner |-> b]}
    /\ UNCHANGED <<clock, viewing, registered, lease, leftAt, relayQ, last>>

(* pairing_health.go queue.attempt: activelyViewing is read at send time,  *)
(* then viewingSilent (or, before PR #19, the row was dropped). One atomic *)
(* step: profileMu is held from the outbox check to the send.              *)
Facts(e) ==
    [ viewedRegistered |-> viewing = e.pane /\ registered,
      notViewing       |-> viewing # e.pane,
      leaseLeftover    |-> leftAt[e.pane] >= 0 /\ clock < leftAt[e.pane] + LeaseTTL ]

HookSend(e) ==
    /\ e \in outbox
    /\ outbox' = outbox \ {e}
    /\ LET viewed == CheckLease /\ LeaseLive(e.pane)
           f == Facts(e)
       IN IF viewed /\ ~SilentNotDrop
            THEN /\ last' = e @@ [delivered |-> FALSE, audible |-> FALSE] @@ f
                 /\ UNCHANGED relayQ
            ELSE /\ relayQ' = relayQ \cup {e @@ [silent |-> viewed \/ ~e.banner] @@ f}
                 /\ UNCHANGED last
    /\ UNCHANGED <<clock, viewing, registered, lease, leftAt, made>>

(* relay-core.mjs apnsDelivery: a banner event alerts the followed Live    *)
(* Activity, or falls back to a banner notification when that alert is not *)
(* accepted; a silent event updates silently. Either way: audible iff not  *)
(* silent.                                                                 *)
RelayDeliver(d) ==
    /\ d \in relayQ
    /\ relayQ' = relayQ \ {d}
    /\ last' = [id |-> d.id, pane |-> d.pane, banner |-> d.banner,
                 viewedRegistered |-> d.viewedRegistered,
                 notViewing |-> d.notViewing,
                 leaseLeftover |-> d.leaseLeftover,
                 delivered |-> TRUE, audible |-> ~d.silent]
    /\ UNCHANGED <<clock, viewing, registered, lease, leftAt, made, outbox>>

Next ==
    \/ \E p \in Panes : Show(p)
    \/ Register
    \/ Leave
    \/ Tick
    \/ \E p \in Panes, b \in BOOLEAN : Make(p, b)
    \/ \E e \in outbox : HookSend(e)
    \/ \E d \in relayQ : RelayDeliver(d)

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
(* Invariants. Each is about the facts at the Hook's decision (its send).  *)

\* F1a: an event of the pane the phone views (presence registered) is never audible.
F1_NoBannerWhileViewing ==
    LET d == last IN d.viewedRegistered => ~d.audible

\* F1b: viewing never drops the event: it still reaches the phone (silent),
\* so state, Live Activity and B10 clearing follow the pane.
F1_EventStillGoes ==
    LET d == last IN d.delivered

\* F1c: a banner event of a pane the phone does not view is audible
\* (in particular the first one after leaving).
F1_AudibleWhenNotViewing ==
    LET d == last IN (d.delivered /\ d.banner /\ d.notViewing) => d.audible

\* F1c, bounded: what still holds when the active:false send can be lost:
\* audible once the lease of the last leave has run out.
F1_AudibleAfterLeaseBound ==
    LET d == last IN (d.delivered /\ d.banner /\ d.notViewing /\ ~d.leaseLeftover) => d.audible

TypeOK ==
    /\ clock \in 0..MaxClock
    /\ viewing \in Panes \cup {None}
    /\ registered \in BOOLEAN
    /\ made \in 0..MaxEvents
    /\ outbox \subseteq Event
=============================================================================
