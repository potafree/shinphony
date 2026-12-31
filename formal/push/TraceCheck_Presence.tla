--------------------------- MODULE TraceCheck_Presence ---------------------------
(***************************************************************************)
(* A recorded trace-v1 bundle as one behaviour of Presence (pattern:       *)
(* TraceCheck_LiveActivity). Steps (tool/trace_to_tla.py), one tick = 10 s *)
(* from the bundle's first record:                                         *)
(*   [op |-> "tick"]                   Tick                                *)
(*   [op |-> "show", pane]             presence.active: the pane in front  *)
(*   [op |-> "register", pane]         and its lease reaching the Hook     *)
(*   [op |-> "leave", cleared]         presence.inactive (cleared: the     *)
(*                                     lease is gone); cleared FALSE also  *)
(*                                     stands for a lost active:false      *)
(*   [op |-> "expired", pane]          presence.expired: no live lease     *)
(*   [op |-> "make", pane, banner]     an event queued (Make)              *)
(*   [op |-> "send", id, silent]       its deliver.accepted (HookSend),    *)
(*                                     push.silent pinned                  *)
(*   [op |-> "deliver", id]            the relay delivers it               *)
(***************************************************************************)
EXTENDS Presence, Sequences

CONSTANT Trace

VARIABLE k

tvars == <<vars, k>>

TraceInit == Init /\ k = 0

Take(r) ==
    CASE r.op = "tick"     -> Tick
      [] r.op = "show"     -> Show(r.pane)
      [] r.op = "register" -> Register /\ viewing = r.pane
      [] r.op = "leave"    -> Leave /\ (IF r.cleared THEN lease' = None ELSE lease' = lease)
      [] r.op = "expired"  -> lease # None /\ lease.pane = r.pane /\ ~LeaseLive(r.pane) /\ UNCHANGED vars
      [] r.op = "make"     -> Make(r.pane, r.banner)
      [] r.op = "send"     -> \E e \in outbox :
                                /\ e.id = r.id
                                /\ HookSend(e)
                                /\ \E d \in relayQ' : d.id = r.id /\ d.silent = r.silent
      [] r.op = "deliver"  -> \E d \in relayQ : d.id = r.id /\ RelayDeliver(d)

TraceNext ==
    /\ k < Len(Trace)
    /\ Take(Trace[k + 1])
    /\ k' = k + 1

TraceDone ==
    /\ k = Len(Trace)
    /\ UNCHANGED tvars

TraceSpec == TraceInit /\ [][TraceNext \/ TraceDone]_tvars
=============================================================================
