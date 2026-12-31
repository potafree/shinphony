---------------------------- MODULE LiveActivity ----------------------------
(***************************************************************************)
(* F5 (iter-20261119-1830-trace-findings F2/F5): a session lifecycle event *)
(* (session_started, session_ended) never takes the Live Activity. A turn  *)
(* event takes it and names its session; a lifecycle event only updates an *)
(* activity that already shows its own session.                            *)
(*                                                                         *)
(* One device following one host. The Hook makes events in time order     *)
(* (`at` = creation order); the relay receives them in any order (outbox   *)
(* retries, network), each once (duplicates are refused by event id).     *)
(*                                                                         *)
(* Code (checked against ShinphonyHook 4c1b306):                           *)
(*   server/relay-core.mjs  POST /v1/events intake                         *)
(*   server/live-activity.mjs  showOnActivity, maybeAutoStart,             *)
(*        queueActivitySync, handleActivity (follow / unfollow)            *)
(***************************************************************************)
EXTENDS Integers, FiniteSets

CONSTANTS
    Sessions,        \* agent sessions on the host
    None,            \* model value: no session (shown_session NULL)
    MaxEvents,       \* events the Hook makes in one run
    MaxStarts,       \* activity (re)starts explored
    PrivateEvents,   \* events may come from a private pairing without lines (no session)
    \* Guards of the real code. TRUE is the code as it is.
    LifecycleGuard,  \* showOnActivity: lifecycle UPDATE ... AND shown_session=?
    AtGuard          \* showOnActivity: an older `at` than shown_at is skipped

ASSUME {LifecycleGuard, AtGuard, PrivateEvents} \subseteq BOOLEAN

Turns == {"task_started", "question", "task_complete"}
Lifecycle == {"session_started", "session_ended"}
\* Events the relay makes itself: push-to-start and the follow-time sync
\* (both category task_started or approval_required, no session).
RelayMade == {"start", "sync"}

VARIABLES
    made,      \* events the Hook made: [id, session, cat, at]
    received,  \* ids the relay took
    la         \* the live_activities row of (device, host)

vars == <<made, received, la>>

NoRow == [exists |-> FALSE, shownSession |-> None, shownAt |-> -1,
          latestCat |-> "none", latestSession |-> None, latestAt |-> -1,
          ownerCat |-> "none", starts |-> 0]

Init ==
    /\ made = {}
    /\ received = {}
    /\ la = NoRow

(* An agent event decided by the Hook (agent_events_handler.go); `at` is   *)
(* its own time (eventAtKey), later than every event made before it.       *)
Make(s, c) ==
    /\ Cardinality(made) < MaxEvents
    /\ made' = made \cup {[id |-> Cardinality(made) + 1, session |-> s, cat |-> c,
                           at |-> Cardinality(made) + 1]}
    /\ UNCHANGED <<received, la>>

(* relay-core.mjs POST /v1/events -> showOnActivity(device, host, eventId, *)
(* details, at). One atomic step: the Durable Object handles one request   *)
(* at a time. A private pairing without lines sends the category but no    *)
(* session (e.session = None).                                             *)
Touches(e) ==
    la.exists /\ (e.cat \notin Lifecycle \/ la.shownSession = e.session)

\* The relay answers live: "older_event" (trace: relay.live_older_event).
\* `if (lifecycle && !details.session) return` comes first: no answer then.
Older(e) ==
    /\ AtGuard
    /\ ~(LifecycleGuard /\ e.cat \in Lifecycle /\ e.session = None)
    /\ Touches(e) /\ la.shownAt # -1 /\ e.at < la.shownAt

Intake(e) ==
    /\ e \in made
    /\ e.id \notin received
    /\ received' = received \cup {e.id}
    /\ LET lifecycle == e.cat \in Lifecycle
       IN
       la' = IF ~la.exists \/ Older(e) THEN la
             \* if (lifecycle && !details.session) return undefined
             ELSE IF LifecycleGuard /\ lifecycle /\ e.session = None THEN la
             ELSE IF ~lifecycle
               \* UPDATE live_activities SET latest_event_id, shown_session, shown_at
               THEN [la EXCEPT !.shownSession = e.session, !.shownAt = e.at,
                               !.latestCat = e.cat, !.latestSession = e.session,
                               !.latestAt = e.at, !.ownerCat = e.cat]
             ELSE IF ~LifecycleGuard \/ la.shownSession = e.session
               \* UPDATE ... SET latest_event_id, shown_at WHERE ... AND shown_session=?
               THEN [la EXCEPT !.shownAt = e.at, !.latestCat = e.cat,
                               !.latestSession = e.session, !.latestAt = e.at]
             ELSE la
    /\ UNCHANGED made

(* live-activity.mjs maybeAutoStart (and the App's own start + follow):    *)
(* a new row, shown_session NULL, latest = the start event.                *)
Start ==
    /\ ~la.exists
    /\ la.starts < MaxStarts
    /\ la' = [NoRow EXCEPT !.exists = TRUE, !.latestCat = "start", !.starts = la.starts + 1]
    /\ UNCHANGED <<made, received>>

(* queueActivitySync on follow: latest_event_id = the sync event; the     *)
(* shown session is left as it is.                                         *)
Sync ==
    /\ la.exists
    /\ la' = [la EXCEPT !.latestCat = "sync", !.latestSession = None, !.latestAt = -1]
    /\ UNCHANGED <<made, received>>

(* handleActivity unfollow / host revoke: DELETE FROM live_activities.     *)
End ==
    /\ la.exists
    /\ la' = [NoRow EXCEPT !.starts = la.starts]
    /\ UNCHANGED <<made, received>>

Next ==
    \/ \E s \in Sessions \cup (IF PrivateEvents THEN {None} ELSE {}), c \in Turns \cup Lifecycle :
           Make(s, c)
    \/ \E e \in made : Intake(e)
    \/ Start
    \/ Sync
    \/ End

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
\* F5: when the activity shows a lifecycle event, it is an event of the
\* session a turn put there.
F5_LifecycleNeverTakes ==
    (la.exists /\ la.latestCat \in Lifecycle)
        => (la.shownSession # None /\ la.latestSession = la.shownSession)

\* F5: only a turn names the shown session.
F5_OwnerIsTurn ==
    la.shownSession # None => la.ownerCat \in Turns

TypeOK ==
    /\ received \subseteq 1..MaxEvents
    /\ la.latestCat \in Turns \cup Lifecycle \cup RelayMade \cup {"none"}
    /\ la.ownerCat \in Turns \cup {"none"}

\* Lessons rule 2 (bonus, not one of the three): a late event never moves the
\* activity back in time while the same activity stands.
NoRewind ==
    [][(la.exists /\ la'.exists /\ la'.starts = la.starts /\ la.shownAt # -1)
         => la'.shownAt >= la.shownAt]_la
=============================================================================
