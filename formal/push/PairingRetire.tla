---------------------------- MODULE PairingRetire ----------------------------
(***************************************************************************)
(* R (iter-20261130-pairing-replace): the user retires pairings the Hook   *)
(* lists (`pairings --stdin` / `--retire-profile`). After the retire       *)
(* answers, nothing more goes to a retired pairing (as after F1b's dead    *)
(* 401 retire); the other pairings still get every event; a batch with an  *)
(* unknown profile moves nothing.                                          *)
(*                                                                         *)
(* One Hook, its pairings (credential files), one worker, one relay that   *)
(* takes everything. One action is one step under one lock (Hook           *)
(* `profileMu`) or one SQL statement.                                      *)
(*                                                                         *)
(* Code (ShinphonyHook branch pairing-status):                             *)
(*   pairings_phone.go   POST /v1/pairings (answerPairings under           *)
(*                       profileMu), retireByUser: Manager.Retire moves    *)
(*                       the file to retired/, UPDATE outbox pending ->    *)
(*                       failed pairing_retired                            *)
(*   agent_events_handler.go  enqueue: one outbox row per profile listed   *)
(*                       (Manager.Profiles) at that moment                 *)
(*   queue.go            next (a pending row), reserve (attempts+1; the    *)
(*                       row stays pending), finish                        *)
(*   pairing_health.go   queue.attempt: profileMu held around the row      *)
(*                       check and send(); delivery.go deliver loads the   *)
(*                       credential inside send()                          *)
(***************************************************************************)
EXTENDS Integers, FiniteSets, TLC

CONSTANTS
    Pairings,        \* the computer's pairings (profiles), all active at start
    Ghost,           \* model value: a profile that is not an active pairing
    MaxEvents,       \* events the agents make
    MaxRetires,      \* user retire requests
    \* Guards of the real code. TRUE is the code as it is.
    RetireUnderLock, \* the retire takes profileMu (the daemon route), so it never
                     \* falls between an attempt's credential read and its send
    CredAtSend,      \* send() reads the credential under the lock, at send time
                     \* (FALSE: the credential read when the row was picked is used)
    DropOwnOnly,     \* the retire fails the retired pairing's pending rows only
                     \* (FALSE: every pending row)
    ValidateFirst    \* every listed profile is checked before anything moves

ASSUME MaxEvents \in Nat /\ MaxRetires \in Nat
ASSUME {RetireUnderLock, CredAtSend, DropOwnOnly, ValidateFirst} \subseteq BOOLEAN
ASSUME Ghost \notin Pairings

None == <<>>
Profiles == Pairings \cup {Ghost}
Ev == 1..MaxEvents

VARIABLES
    active,    \* pairings whose credential file is in place
    retired,   \* pairings whose retire has answered the user
    made,      \* events made so far
    snap,      \* enqueue in progress: [e, profiles listed] or None
    rows,      \* [Ev \X Pairings -> {"none","pending","sent","failed"}]
    worker,    \* the attempt in progress: None, or [e, p, cred, stage]
    relay,     \* <<e, p>> the relay took
    late,      \* <<e, p>> the relay took after p's retire answered
    retires,   \* retire requests made
    aborts     \* the moved sets of retire requests that answered an error

vars == <<active, retired, made, snap, rows, worker, relay, late, retires, aborts>>

Init ==
    /\ active = Pairings
    /\ retired = {}
    /\ made = 0
    /\ snap = None
    /\ rows = [x \in Ev \X Pairings |-> "none"]
    /\ worker = None
    /\ relay = {}
    /\ late = {}
    /\ retires = 0
    /\ aborts = {}

Locked == worker # None /\ worker.stage = "loaded"

(* agentEventsHandler: Manager.Profiles lists the credential files...      *)
EnqueueList ==
    /\ snap = None /\ made < MaxEvents
    /\ snap' = [e |-> made + 1, ps |-> active]
    /\ made' = made + 1
    /\ UNCHANGED <<active, retired, rows, worker, relay, late, retires, aborts>>

(* ...then q.enqueue inserts one pending row per listed profile. A retire  *)
(* may fall in between: the row of a retired pairing is still inserted.    *)
EnqueueWrite ==
    /\ snap # None
    /\ rows' = [x \in Ev \X Pairings |-> IF x[1] = snap.e /\ x[2] \in snap.ps THEN "pending" ELSE rows[x]]
    /\ snap' = None
    /\ UNCHANGED <<active, retired, made, worker, relay, late, retires, aborts>>

(* queue.next + reserve: the worker picks a pending row (no lock). The     *)
(* row stays pending. `cred` is what a credential read now would give.     *)
Pick(e, p) ==
    /\ worker = None /\ rows[e, p] = "pending"
    /\ worker' = [e |-> e, p |-> p, cred |-> p \in active, stage |-> "picked"]
    /\ UNCHANGED <<active, retired, made, snap, rows, relay, late, retires, aborts>>

(* queue.attempt takes profileMu; deliver() loads the credential: a moved  *)
(* file is credential_unavailable, the row fails, nothing is sent.         *)
Load ==
    /\ worker # None /\ worker.stage = "picked"
    /\ LET has == IF CredAtSend THEN worker.p \in active ELSE worker.cred
       IN IF has
          THEN /\ worker' = [worker EXCEPT !.stage = "loaded"]
               /\ UNCHANGED rows
          ELSE /\ worker' = None
               /\ rows' = [rows EXCEPT ![worker.e, worker.p] = "failed"]
    /\ UNCHANGED <<active, retired, made, snap, relay, late, retires, aborts>>

(* ...the relay takes it; finish(); profileMu released.                    *)
Post ==
    /\ Locked
    /\ relay' = relay \cup {<<worker.e, worker.p>>}
    /\ late' = IF worker.p \in retired THEN late \cup {<<worker.e, worker.p>>} ELSE late
    /\ rows' = [rows EXCEPT ![worker.e, worker.p] = "sent"]
    /\ worker' = None
    /\ UNCHANGED <<active, retired, made, snap, retires, aborts>>

(* POST /v1/pairings: answerPairings with retireProfiles = S, under        *)
(* profileMu. All known first (ValidateFirst), then for each: Retire (file *)
(* to retired/) and the pending rows to failed; then the answer.           *)
Retire(S) ==
    /\ retires < MaxRetires
    /\ RetireUnderLock => ~Locked
    /\ LET moved == IF ValidateFirst /\ ~(S \subseteq active) THEN {} ELSE S \cap active
           ok == S \subseteq active
       IN /\ active' = active \ moved
          /\ retired' = IF ok THEN retired \cup moved ELSE retired
          /\ aborts' = IF ok THEN aborts ELSE aborts \cup {moved}
          /\ rows' = [x \in Ev \X Pairings |->
                        IF rows[x] = "pending" /\ (x[2] \in moved \/ (~DropOwnOnly /\ moved # {}))
                        THEN "failed" ELSE rows[x]]
    /\ retires' = retires + 1
    /\ UNCHANGED <<made, snap, worker, relay, late>>

Next ==
    \/ EnqueueList \/ EnqueueWrite
    \/ \E e \in Ev, p \in Pairings : Pick(e, p)
    \/ Load \/ Post
    \/ \E S \in (SUBSET Profiles) \ {{}} : Retire(S)

Spec == Init /\ [][Next]_vars

Quiet == made = MaxEvents /\ snap = None /\ worker = None /\ \A x \in Ev \X Pairings : rows[x] # "pending"

TypeOK ==
    /\ active \subseteq Pairings /\ retired \subseteq Pairings
    /\ rows \in [Ev \X Pairings -> {"none", "pending", "sent", "failed"}]
    /\ relay \subseteq Ev \X Pairings /\ late \subseteq relay

(* R1: after a retire answers, the relay gets nothing more for it.         *)
R1_NothingAfterRetire == late = {}

(* R2: every event made reaches every pairing never retired, once the     *)
(* queue is quiet (the relay takes everything here).                       *)
R2_OthersStillDeliver ==
    Quiet => \A e \in 1..made, p \in active :
                 rows[e, p] # "none" => <<e, p>> \in relay

(* R3: a request with an unknown profile answers an error and moves       *)
(* nothing.                                                                *)
R3_AllOrNothing == \A m \in aborts : m = {}

(* Retired is what moved: the answer never names a pairing still active.   *)
R4_RetiredIsMoved == retired \cap active = {}
=============================================================================
