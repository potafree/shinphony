------------------------------ MODULE RexStatus ------------------------------
(***************************************************************************)
(* K1 (iter-20261126-rex): a Rex block's program reports its state through *)
(* two sources, our agent hook (when one of our agents runs in the block)  *)
(* and Rex Program Status (OSC 7501, also emitted by Rex's own skill hooks *)
(* for Claude/Codex). At most one event is delivered per (block,           *)
(* transition).                                                            *)
(*                                                                         *)
(* A transition is the program entering its next state (working, blocked, *)
(* done). Rex may report the same state again with a new updated_at        *)
(* (Repeat) and re-sends current records when the Hook (re)subscribes      *)
(* (Resubscribe, same updated_at).                                         *)
(*                                                                         *)
(* Code (ShinphonyHook 40d61f9):                                           *)
(*   rex_status.go  rexStatus: INSERT rex_status (last state per block),   *)
(*        rule 2 `previous == r.State` -> rex.status_repeated, rule 1      *)
(*        `rexHookedAgent(r) || rexOwned` -> rex.status_shadowed, rule 3   *)
(*        eventID("rex-status", instance, block, record id, state,         *)
(*        updated_at)                                                      *)
(* In an agent block Rex's record names the agent (app/effective_app       *)
(* claude, codex, ...), so AgentApp shadows it from the first record,      *)
(* whatever the order of the two sources.                                  *)
(*   rex_status.go  agent hook event with REX_BLOCK -> rex_owners          *)
(*   Relay /v1/events: a duplicate event id is refused                     *)
(***************************************************************************)
EXTENDS Integers, FiniteSets, Sequences, TLC

CONSTANTS
    Blocks,          \* Rex terminal blocks
    AgentBlocks,     \* blocks where one of our agents runs (our hook reports)
    Steps,           \* transitions each program makes
    MaxRepeats,      \* same-state reports with a new updated_at
    MaxResubscribes, \* Hook restarts / re-subscribes (Rex replays current records)
    MaxSessionEnds,  \* agent session_end in a block (rex_owners row deleted)
    \* Guards of the real code. TRUE is the code as it is.
    Owner,           \* rule 1: a block with an agent-hook session is owned by it
    AgentApp,        \* rule 1: a Rex record whose app is an agent our hooks cover
                     \* is never delivered (the block is the agent hook's)
    TransitionsOnly, \* rule 2: the same state again is not delivered
    StableIds,       \* rule 3: the event id is the record's, so a replay repeats it
    \* Environment.
    HookFirst        \* our agent hook's first event of a block reaches the Hook
                     \* before Rex's status of that block

ASSUME AgentBlocks \subseteq Blocks
ASSUME {Owner, AgentApp, TransitionsOnly, StableIds, HookFirst} \subseteq BOOLEAN

VARIABLES
    phase,      \* [Blocks -> 0..Steps]: transitions the program has made
    upd,        \* [Blocks -> Nat]: updated_at version of the block's current record
    agentQ,     \* [Blocks -> Seq(transition)]: our hook's events, in order
    rexQ,       \* [Blocks -> Seq([t, u])]: Rex's notes on the block's stream, in order
    owned,      \* rex_owners
    last,       \* rex_status: last state recorded per block (0 none)
    repeats,    \* Repeat actions taken
    resubs,     \* Resubscribe actions taken
    ends,       \* SessionEnd actions taken
    fresh,      \* counter for ids that are not the record's (StableIds = FALSE)
    accepted,   \* event ids the relay accepted
    delivered   \* events that reached the phone: [b, t, id]

vars == <<phase, upd, agentQ, rexQ, owned, last, repeats, resubs, ends, fresh, accepted, delivered>>

Init ==
    /\ phase = [b \in Blocks |-> 0]
    /\ upd = [b \in Blocks |-> 0]
    /\ agentQ = [b \in Blocks |-> <<>>]
    /\ rexQ = [b \in Blocks |-> <<>>]
    /\ owned = {}
    /\ last = [b \in Blocks |-> 0]
    /\ repeats = 0
    /\ resubs = 0
    /\ ends = 0
    /\ fresh = 0
    /\ accepted = {}
    /\ delivered = {}

(* Relay /v1/events: an id it already has is refused as a duplicate.        *)
Send(id, b, t) ==
    IF id \in accepted
    THEN UNCHANGED <<accepted, delivered>>
    ELSE /\ accepted' = accepted \cup {id}
         /\ delivered' = delivered \cup {[b |-> b, t |-> t, id |-> id]}

(* The program in block b enters its next state: Rex records it (OSC 7501)  *)
(* and, in an agent block, our hook fires for the same turn.               *)
Advance(b) ==
    /\ phase[b] < Steps
    /\ phase' = [phase EXCEPT ![b] = @ + 1]
    /\ upd' = [upd EXCEPT ![b] = 0]
    /\ rexQ' = [rexQ EXCEPT ![b] = Append(@, [t |-> phase[b] + 1, u |-> 0])]
    /\ agentQ' = IF b \in AgentBlocks
                 THEN [agentQ EXCEPT ![b] = Append(@, phase[b] + 1)]
                 ELSE agentQ
    /\ UNCHANGED <<owned, last, repeats, resubs, ends, fresh, accepted, delivered>>

(* The program reports the same state again (a new updated_at).            *)
Repeat(b) ==
    /\ phase[b] > 0
    /\ repeats < MaxRepeats
    /\ repeats' = repeats + 1
    /\ upd' = [upd EXCEPT ![b] = @ + 1]
    /\ rexQ' = [rexQ EXCEPT ![b] = Append(@, [t |-> phase[b], u |-> upd[b] + 1])]
    /\ UNCHANGED <<phase, agentQ, owned, last, resubs, ends, fresh, accepted, delivered>>

(* The Hook restarts or re-subscribes: Rex re-sends every current record.  *)
(* rex_status and rex_owners are on disk and survive.                      *)
Resubscribe ==
    /\ resubs < MaxResubscribes
    /\ resubs' = resubs + 1
    /\ rexQ' = [b \in Blocks |->
                 IF phase[b] > 0 THEN Append(rexQ[b], [t |-> phase[b], u |-> upd[b]]) ELSE rexQ[b]]
    /\ UNCHANGED <<phase, upd, agentQ, owned, last, repeats, ends, fresh, accepted, delivered>>

(* agent_events.go: our hook's event; its REX_BLOCK makes the block owned. *)
AgentHook(b) ==
    /\ agentQ[b] # <<>>
    /\ agentQ' = [agentQ EXCEPT ![b] = Tail(@)]
    /\ owned' = owned \cup {b}
    /\ Send(<<"agent", b, Head(agentQ[b])>>, b, Head(agentQ[b]))
    /\ UNCHANGED <<phase, upd, rexQ, last, repeats, resubs, ends, fresh>>

(* rex_status.go noteRexOwner: the agent session ends (session_end), its   *)
(* rex_owners row is deleted; the agent's next session in the block owns   *)
(* it again only from its first hook event.                                *)
SessionEnd(b) ==
    /\ b \in owned
    /\ ends < MaxSessionEnds
    /\ ends' = ends + 1
    /\ owned' = owned \ {b}
    /\ UNCHANGED <<phase, upd, agentQ, rexQ, last, repeats, resubs, fresh, accepted, delivered>>

(* rex_status.go rexStatus for one note.                                   *)
RexStatus(b) ==
    /\ rexQ[b] # <<>>
    /\ HookFirst /\ b \in AgentBlocks => b \in owned
    /\ LET n == Head(rexQ[b]) IN
       /\ rexQ' = [rexQ EXCEPT ![b] = Tail(@)]
       /\ last' = [last EXCEPT ![b] = n.t]
       /\ IF \/ TransitionsOnly /\ last[b] = n.t
             \/ AgentApp /\ b \in AgentBlocks
             \/ Owner /\ b \in owned
          THEN UNCHANGED <<accepted, delivered, fresh>>
          ELSE IF StableIds
               THEN /\ Send(<<"rex", b, n.t, n.u>>, b, n.t)
                    /\ UNCHANGED fresh
               ELSE /\ fresh' = fresh + 1
                    /\ Send(<<"rex", b, n.t, n.u, fresh + 1>>, b, n.t)
    /\ UNCHANGED <<phase, upd, agentQ, owned, repeats, resubs, ends>>

Next ==
    \/ \E b \in Blocks : Advance(b) \/ Repeat(b) \/ AgentHook(b) \/ RexStatus(b) \/ SessionEnd(b)
    \/ Resubscribe

Spec == Init /\ [][Next]_vars

Done ==
    \A b \in Blocks : phase[b] = Steps /\ agentQ[b] = <<>> /\ rexQ[b] = <<>>

TypeOK ==
    /\ phase \in [Blocks -> 0..Steps]
    /\ owned \subseteq AgentBlocks
    /\ \A d \in delivered : d.b \in Blocks /\ d.t \in 1..Steps

(* K1: at most one delivered event per (block, transition).                *)
K1_OnePerTransition ==
    \A b \in Blocks, t \in 1..Steps :
        Cardinality({d \in delivered : d.b = b /\ d.t = t}) <= 1

(* Liveness of the other half, as a state check: once everything is        *)
(* processed, every transition of every block was delivered once.          *)
K1_EveryTransitionDelivered ==
    Done => \A b \in Blocks, t \in 1..Steps : \E d \in delivered : d.b = b /\ d.t = t
=============================================================================
