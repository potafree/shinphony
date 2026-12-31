---------------------------- MODULE HomeInventory ----------------------------
(***************************************************************************)
(* State invariants A1-A9 (state_invariants_20261117.md §A): the rows Home *)
(* shows for one host, merged from a live read over SSH, the relay         *)
(* snapshot and tapped pushes that arrive in any order, and the new        *)
(* EntryRead (iter-20261126-home-truth): one SSH read per host when Home   *)
(* opens or the app resumes.                                               *)
(*                                                                         *)
(* One host, one clock (host and phone agree). Every host change takes a  *)
(* tick, so two documents generated at the same tick say the same thing.   *)
(*                                                                         *)
(* Code (checked against ShinphonyApp 2a01141):                            *)
(*   lib/src/agent_inventory.dart  AgentInventoryStore: setLive,           *)
(*        setRemote, recordPush, viewFor, _joinable, retainHosts,          *)
(*        clearHost                                                        *)
(*   lib/src/conversation_tree_controller.dart  refresh, _poll            *)
(*        (onInventory only with an inventory; a failure sets _errors)     *)
(*   lib/src/conversation_discovery.dart  ConversationDiscoveryPool.poll  *)
(*        (allowConnect FALSE: no SSH, no inventory)                       *)
(*   lib/app/home.dart  _bindTree (onInventory -> setLive),                *)
(*        _syncTreeVisibility (show/hide), didChangeAppLifecycleState      *)
(*   lib/src/agent_remote_sync.dart  _pass (setPrivateHosts, setRemote)    *)
(*   lib/src/push_tap_execution.dart  executePushTap (unknown host: no     *)
(*        row; else recordAgentPush)                                       *)
(*   lib/src/app_controller.dart  _deleteServer, connectWouldPrompt        *)
(***************************************************************************)
EXTENDS Integers, FiniteSets

CONSTANTS
    Convs,          \* conversations (panes) of the host
    States,         \* agent states a row can show
    Asks,           \* the state that asks for the user (A8: never replaces a settled row within one tick)
    MaxTime,        \* clock bound
    Stale,          \* A5: a relay base this many ticks old is "Not seen recently"
    MaxReads,       \* live reads made (tree polls and entry reads)
    MaxPublishes,   \* relay snapshots the Hook publishes
    MaxPushes,      \* pushes the Hook sends (each one tapped at most once)
    \* Rules of the code. TRUE is the code as it is (or, for the A6 and
    \* EntryRead rules, as iter-20261126-home-truth step 2 makes it).
    Fresher,        \* A1: the base is the later of live and relay (viewFor relayIsFresher)
    LiveOlderGuard, \* A1: setLive ignores a read older than the one it has
    PushSinceGuard, \* A2: a push from before the base is not shown (viewFor overlay)
    PushMonotonic,  \* A8: recordPush skips a push older than the pane's row
    JoinByPane,     \* A7: a push and a base row of the same pane are one row (_overlayKeyFor)
    StaleGuard,     \* A5: a stale relay base shows no rows
    FailKeeps,      \* A9: a failed read calls nothing (_poll: onInventory only with an inventory)
    ClearOnRemove,  \* A6: removing the host clears its rows (FALSE: _deleteServer before step 2)
    DropRemoved,    \* A6: a read, snapshot or push that lands after the removal is dropped
    EntryReads,     \* the new action is in the model
    CheckPrompt,    \* EntryRead: a host whose connect would prompt is not read (connectWouldPrompt)
    DeliveryLag,    \* a push's time is its delivery date on the phone (AppDelegate deliveredAt), not the event's
    TapConnects,    \* a push tap opens or attaches a tab on its host (executePushTap), so the tree polls it
    EventTimeOrder  \* the invariant orders facts by the host's event times instead of the app's

None == "none"
Slots == States \cup {None}
Times == -1..MaxTime
NoDoc == [gen |-> -1, rows |-> [c \in Convs |-> None]]
NoPush == [s |-> None, since |-> -1, at |-> -1]
\* A fact the app learned about one conversation: its time, the source's rank
\* at a tie (relay 0 < live 1 < push 2: a tie goes to live, A1; a push not
\* before the base is shown, A2) and the state it says.
NoFact == [t |-> -1, r |-> -1, s |-> None]

ASSUME Asks \in States /\ MaxTime \in Nat /\ Stale \in Nat \ {0}
ASSUME \A f \in {Fresher, LiveOlderGuard, PushSinceGuard, PushMonotonic, JoinByPane,
                 StaleGuard, FailKeeps, ClearOnRemove, DropRemoved, EntryReads,
                 CheckPrompt, DeliveryLag, TapConnects, EventTimeOrder} : f \in BOOLEAN

VARIABLES
    now,          \* the clock
    host,         \* what the host's conversations are now
    connected,    \* the app has a connected tab on the host (the tree polls it)
    needsPrompt,  \* a connect would ask for Face ID or a password now
    homeOpen,     \* Home is on screen and the app in front
    entryDue,     \* Home opened or the app resumed; this entry's read not made yet
    liveNet,      \* live reads in flight (made, not answered)
    relayNet,     \* relay snapshots published, not fetched yet
    pushNet,      \* pushes sent, not tapped yet
    live,         \* the store's live read (_live)
    remote,       \* the store's relay snapshot (_remote)
    pushes,       \* the store's pushed row per conversation (_pushes)
    removed,      \* the user removed the host
    known,        \* per conversation, the newest fact received (EventTimeOrder: by event time)
    reads, publishes, pushesMade,
    prompted      \* a read asked for Face ID

vars == <<now, host, connected, needsPrompt, homeOpen, entryDue, liveNet, relayNet,
          pushNet, live, remote, pushes, removed, known, reads, publishes,
          pushesMade, prompted>>

Docs == [gen : Times, rows : [Convs -> Slots]]
PushRows == [s : Slots, since : Times, at : Times]
Facts == [t : Times, r : -1..2, s : Slots]

TypeOK ==
    /\ now \in 0..MaxTime
    /\ host \in [Convs -> Slots]
    /\ connected \in BOOLEAN /\ needsPrompt \in BOOLEAN
    /\ homeOpen \in BOOLEAN /\ entryDue \in BOOLEAN
    /\ liveNet \subseteq Docs /\ relayNet \subseteq Docs
    /\ pushNet \subseteq [c : Convs, s : States, at : Times]
    /\ live \in Docs /\ remote \in Docs
    /\ pushes \in [Convs -> PushRows]
    /\ removed \in BOOLEAN
    /\ known \in [Convs -> Facts]
    /\ prompted \in BOOLEAN

Doc == [gen |-> now, rows |-> host]

\* Learn a fact. Same time and rank: a later push replaces an earlier one
\* unless it asks and the earlier one did not (recordPush, A8 "within a
\* second"); documents of one time and source say the same thing.
Learn(k, t, r, s) ==
    IF t > k.t \/ (t = k.t /\ (r > k.r \/ (r = k.r /\ ~(r = 2 /\ s = Asks /\ k.s # Asks))))
    THEN [t |-> t, r |-> r, s |-> s]
    ELSE k

LearnDoc(k, m, r) == [c \in Convs |-> Learn(k[c], m.gen, r, m.rows[c])]

-----------------------------------------------------------------------------
(* The view: AgentInventoryStore.viewFor.                                   *)

UseRelay ==
    IF Fresher
    THEN remote # NoDoc /\ (live = NoDoc \/ remote.gen > live.gen)
    ELSE live = NoDoc /\ remote # NoDoc
Base == IF UseRelay THEN remote ELSE live
NotSeen == UseRelay /\ now - remote.gen >= Stale
Overlay(c) ==
    /\ pushes[c].since >= 0
    /\ (Base = NoDoc \/ ~PushSinceGuard \/ pushes[c].since >= Base.gen)
BaseRow(c) == Base # NoDoc /\ Base.rows[c] # None

Shown ==
    IF NotSeen /\ StaleGuard THEN {}
    ELSE {[c |-> c, s |-> Base.rows[c], src |-> "base"] :
              c \in {x \in Convs : BaseRow(x) /\ ~(Overlay(x) /\ JoinByPane)}}
         \cup {[c |-> c, s |-> pushes[c].s, src |-> "push"] : c \in {x \in Convs : Overlay(x)}}

ShownStates(c) == {row.s : row \in {x \in Shown : x.c = c}}

-----------------------------------------------------------------------------
(* The host.                                                                *)

\* An agent changes state (or its pane closes: None). One tick per change.
HostSet(c, s, push) ==
    /\ now < MaxTime /\ s # host[c]
    /\ push => (s # None /\ pushesMade < MaxPushes)
    /\ now' = now + 1
    /\ host' = [host EXCEPT ![c] = s]
    /\ pushNet' = IF push THEN pushNet \cup {[c |-> c, s |-> s, at |-> now + 1]} ELSE pushNet
    /\ pushesMade' = IF push THEN pushesMade + 1 ELSE pushesMade
    /\ UNCHANGED <<connected, needsPrompt, homeOpen, entryDue, liveNet, relayNet, live,
                   remote, pushes, removed, known, reads, publishes, prompted>>

Tick ==
    /\ now < MaxTime /\ now' = now + 1
    /\ UNCHANGED <<host, connected, needsPrompt, homeOpen, entryDue, liveNet, relayNet,
                   pushNet, live, remote, pushes, removed, known, reads,
                   publishes, pushesMade, prompted>>

\* The Hook publishes its sealed inventory to the relay (generatedAt = now).
Publish ==
    /\ publishes < MaxPublishes
    /\ relayNet' = relayNet \cup {Doc} /\ publishes' = publishes + 1
    /\ UNCHANGED <<now, host, connected, needsPrompt, homeOpen, entryDue, liveNet, pushNet,
                   live, remote, pushes, removed, known, reads, pushesMade, prompted>>

-----------------------------------------------------------------------------
(* The app's environment.                                                   *)

\* A tab connects or drops (the tree's candidates: connected or open tabs).
Toggle(which) ==
    /\ \/ which = "conn" /\ connected' = ~connected /\ UNCHANGED needsPrompt
       \* The Face ID window opens or closes (biometricGate.hasOpenWindow).
       \/ which = "prompt" /\ needsPrompt' = ~needsPrompt /\ UNCHANGED connected
    /\ UNCHANGED <<now, host, homeOpen, entryDue, liveNet, relayNet, pushNet, live, remote,
                   pushes, removed, known, reads, publishes, pushesMade, prompted>>

\* Home comes on screen, or the app resumes on Home (_syncTreeVisibility,
\* didChangeAppLifecycleState resumed): an entry is due.
HomeOpen ==
    /\ ~homeOpen /\ homeOpen' = TRUE /\ entryDue' = EntryReads
    /\ UNCHANGED <<now, host, connected, needsPrompt, liveNet, relayNet, pushNet, live,
                   remote, pushes, removed, known, reads, publishes, pushesMade, prompted>>

\* Home leaves the screen or the app goes to the background: a due entry
\* read is cancelled; a read already in flight still answers.
HomeClose ==
    /\ homeOpen /\ homeOpen' = FALSE /\ entryDue' = FALSE
    /\ UNCHANGED <<now, host, connected, needsPrompt, liveNet, relayNet, pushNet, live,
                   remote, pushes, removed, known, reads, publishes, pushesMade, prompted>>

\* _deleteServer. Before step 2 it leaves the store alone (retainHosts runs
\* only at the next launch).
HostRemoved ==
    /\ ~removed /\ removed' = TRUE
    /\ IF ClearOnRemove
       THEN live' = NoDoc /\ remote' = NoDoc /\ pushes' = [c \in Convs |-> NoPush]
       ELSE UNCHANGED <<live, remote, pushes>>
    /\ UNCHANGED <<now, host, connected, needsPrompt, homeOpen, entryDue, liveNet, relayNet,
                   pushNet, known, reads, publishes, pushesMade, prompted>>

-----------------------------------------------------------------------------
(* Reads.                                                                   *)

\* ConversationTreeController.refresh/_poll while Home is visible: only a
\* connected machine (or one with open tabs); the read is generated now.
TreePoll ==
    /\ homeOpen /\ connected /\ ~removed /\ reads < MaxReads
    /\ liveNet' = liveNet \cup {Doc} /\ reads' = reads + 1
    /\ UNCHANGED <<now, host, connected, needsPrompt, homeOpen, entryDue, relayNet, pushNet,
                   live, remote, pushes, removed, known, publishes, pushesMade, prompted>>

\* EntryRead (iter-20261126-home-truth step 2: HomeEntryReads.enter, one per
\* host on Home open / resume, through the same pool and setLive). A host
\* whose connect would prompt is skipped: it keeps its snapshot until tapped.
EntryRead ==
    /\ EntryReads /\ homeOpen /\ entryDue /\ ~removed /\ reads < MaxReads
    /\ entryDue' = FALSE
    /\ IF needsPrompt /\ CheckPrompt
       THEN UNCHANGED <<liveNet, reads, prompted>>
       ELSE /\ liveNet' = liveNet \cup {Doc} /\ reads' = reads + 1
            /\ prompted' = (prompted \/ needsPrompt)
    /\ UNCHANGED <<now, host, connected, needsPrompt, homeOpen, relayNet, pushNet, live,
                   remote, pushes, removed, known, publishes, pushesMade>>

\* A read answers: onInventory -> AgentInventoryStore.setLive.
LiveArrive(m) ==
    /\ liveNet' = liveNet \ {m}
    /\ IF removed /\ DropRemoved
       THEN UNCHANGED <<live, known>>
       ELSE /\ live' = IF LiveOlderGuard /\ live # NoDoc /\ m.gen < live.gen THEN live ELSE m
            /\ known' = LearnDoc(known, m, 1)
    /\ UNCHANGED <<now, host, connected, needsPrompt, homeOpen, entryDue, relayNet, pushNet,
                   remote, pushes, removed, reads, publishes, pushesMade, prompted>>

\* A read fails (timeout, unreachable, no inventory): _poll sets _errors and
\* calls no setLive. The broken variant takes a failure for an empty read.
LiveFail(m) ==
    /\ liveNet' = liveNet \ {m}
    /\ live' = IF FailKeeps THEN live ELSE [gen |-> now, rows |-> [c \in Convs |-> None]]
    /\ UNCHANGED <<now, host, connected, needsPrompt, homeOpen, entryDue, relayNet, pushNet,
                   remote, pushes, removed, known, reads, publishes, pushesMade, prompted>>

\* AgentRemoteSync._pass -> setRemote (older snapshots ignored). A pass that
\* was in flight when the host was removed still holds it in _private.
RelayArrive(m) ==
    /\ relayNet' = relayNet \ {m}
    /\ IF removed /\ DropRemoved
       THEN UNCHANGED <<remote, known>>
       ELSE /\ remote' = IF remote # NoDoc /\ m.gen < remote.gen THEN remote ELSE m
            /\ known' = LearnDoc(known, m, 0)
    /\ UNCHANGED <<now, host, connected, needsPrompt, homeOpen, entryDue, liveNet, pushNet,
                   live, pushes, removed, reads, publishes, pushesMade, prompted>>

\* A notification or Live Activity tap: executePushTap -> recordPush. A tap
\* for a host the app no longer has records nothing (executeIgnored).
PushTap(p) ==
    /\ ~removed
    /\ pushNet' = pushNet \ {p}
    /\ LET since == IF DeliveryLag THEN now ELSE p.at
           prev == pushes[p.c]
           skip == PushMonotonic /\ prev.since >= 0 /\
                   (since < prev.since \/ (since = prev.since /\ p.s = Asks /\ prev.s # Asks))
       IN /\ pushes' = IF skip THEN pushes
                       ELSE [pushes EXCEPT ![p.c] = [s |-> p.s, since |-> since, at |-> p.at]]
          /\ known' = [known EXCEPT ![p.c] = Learn(@, IF EventTimeOrder THEN p.at ELSE since, 2, p.s)]
    /\ connected' = (connected \/ TapConnects)
    /\ UNCHANGED <<now, host, needsPrompt, homeOpen, entryDue, liveNet, relayNet,
                   live, remote, removed, reads, publishes, pushesMade, prompted>>

-----------------------------------------------------------------------------

Init ==
    /\ now = 0
    /\ host = [c \in Convs |-> CHOOSE s \in States : s # Asks]
    /\ connected = FALSE /\ needsPrompt \in BOOLEAN
    /\ homeOpen = FALSE /\ entryDue = FALSE
    /\ liveNet = {} /\ relayNet = {} /\ pushNet = {}
    /\ live = NoDoc /\ remote = NoDoc /\ pushes = [c \in Convs |-> NoPush]
    /\ removed = FALSE
    /\ known = [c \in Convs |-> NoFact]
    /\ reads = 0 /\ publishes = 0 /\ pushesMade = 0
    /\ prompted = FALSE

Next ==
    \/ \E c \in Convs, s \in Slots, push \in BOOLEAN : HostSet(c, s, push)
    \/ Tick \/ Publish
    \/ \E which \in {"conn", "prompt"} : Toggle(which)
    \/ HomeOpen \/ HomeClose \/ HostRemoved
    \/ TreePoll \/ EntryRead
    \/ \E m \in liveNet : LiveArrive(m) \/ LiveFail(m)
    \/ \E m \in relayNet : RelayArrive(m)
    \/ \E p \in pushNet : PushTap(p)

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
(* Invariants.                                                              *)

\* A1/A2/A8: what Home shows of a conversation is what the newest input the
\* app received says, whatever order the inputs arrived in. Newest by the
\* times the app has; with EventTimeOrder, by when it happened on the host.
\* Not while the host is "Not seen recently" (A5).
Says(k) == IF k.t < 0 \/ k.s = None THEN {} ELSE {k.s}
A1_NewestWins == (~removed /\ ~NotSeen) => \A c \in Convs : ShownStates(c) = Says(known[c])

\* Finding 2 bounded: once a live read generated after every tapped push has
\* arrived, Home shows what happened last on the host. With TapConnects the
\* tap leaves the host connected, so the tree's next poll is that read.
LagEndsAtNextRead ==
    (~removed /\ ~NotSeen /\ live # NoDoc /\ \A c \in Convs : live.gen > pushes[c].since)
        => \A c \in Convs : ShownStates(c) = Says(known[c])

\* A7: one row per conversation.
A7_OneRow == \A r1, r2 \in Shown : r1.c = r2.c => r1 = r2

\* A5: a relay base older than Stale shows no rows, whatever the pushes say.
A5_StaleShowsNothing == (UseRelay /\ now - remote.gen >= Stale) => Shown = {}

\* A6: a removed host keeps nothing.
A6_RemovedKeepsNothing ==
    removed => (live = NoDoc /\ remote = NoDoc /\ \A c \in Convs : pushes[c] = NoPush)

\* A9: a failed read changes nothing that is shown.
A9_FailChangesNothing == [][(\E m \in liveNet : LiveFail(m)) => Shown' = Shown]_vars

\* No Face ID from a read the user did not ask for.
NoPromptFromEntry == ~prompted
=============================================================================
