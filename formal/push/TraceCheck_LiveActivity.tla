------------------------- MODULE TraceCheck_LiveActivity -------------------------
(***************************************************************************)
(* A recorded trace-v1 bundle as one behaviour of LiveActivity. The trace *)
(* (tool/trace_to_tla.py) is a sequence of steps; a cursor k walks it and *)
(* each step pins the action and its arguments. TLC accepts the run iff   *)
(* the model can take every step (no deadlock before k = Len(Trace)) and  *)
(* the invariants hold at every step. A deadlock names the first step the *)
(* model cannot take: Trace[k + 1] in the last state TLC prints.          *)
(*                                                                         *)
(* Steps:                                                                  *)
(*   [op |-> "start"]                  the phone follows the host (Start)  *)
(*   [op |-> "make", session, cat]     the Hook made an event (Make)       *)
(*   [op |-> "intake", id, older]      the relay took event id; older: it  *)
(*                                     answered live: "older_event"; left  *)
(*                                     out without relay records           *)
(*   [op |-> "intake", id, live]       a relay that answers took / kept /  *)
(*                                     older_event ("none": no activity)   *)
(*   [op |-> "shows", at]              observed: the activity shows the    *)
(*                                     event made at `at` (-1: none)       *)
(***************************************************************************)
EXTENDS LiveActivity, Sequences

CONSTANT Trace

VARIABLE k

tvars == <<vars, k>>

TraceInit == Init /\ k = 0

Live(e, v) ==
    CASE v = "took"        -> la.exists /\ ~Older(e) /\ la'.latestAt = e.at
      [] v = "kept"        -> la.exists /\ ~Older(e) /\ la' = la
      [] v = "older_event" -> Older(e)
      [] v = "none"        -> ~la.exists

Take(r) ==
    CASE r.op = "start"  -> Start
      [] r.op = "make"   -> Make(r.session, r.cat)
      [] r.op = "intake" -> \E e \in made :
                                /\ e.id = r.id
                                /\ IF "older" \in DOMAIN r THEN Older(e) = r.older ELSE TRUE
                                /\ Intake(e)
                                /\ IF "live" \in DOMAIN r THEN Live(e, r.live) ELSE TRUE
      [] r.op = "shows"  -> la.exists /\ la.latestAt = r.at /\ UNCHANGED vars

TraceNext ==
    /\ k < Len(Trace)
    /\ Take(Trace[k + 1])
    /\ k' = k + 1

\* The end of the trace: stutter, so that only a step the model cannot take
\* deadlocks.
TraceDone ==
    /\ k = Len(Trace)
    /\ UNCHANGED tvars

TraceSpec == TraceInit /\ [][TraceNext \/ TraceDone]_tvars
=============================================================================
