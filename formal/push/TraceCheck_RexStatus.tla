-------------------------- MODULE TraceCheck_RexStatus --------------------------
(***************************************************************************)
(* A recorded trace-v1 bundle as one behaviour of RexStatus (pattern:      *)
(* TraceCheck_LiveActivity). Steps (tool/trace_to_tla.py):                 *)
(*   [op |-> "advance", b]   the block's program enters its next state     *)
(*                           (a new state in an agent input or a Rex record) *)
(*   [op |-> "agent", b]     our hook's input for the block (REX_BLOCK)    *)
(*   [op |-> "repeat", b]    Rex reports the block's state again           *)
(*   [op |-> "rex", b, sent] a rex record: rex.status (sent) or            *)
(*                           rex.status_shadowed / rex.status_repeated     *)
(***************************************************************************)
EXTENDS RexStatus

CONSTANT Trace

VARIABLE k

tvars == <<vars, k>>

TraceInit == Init /\ k = 0

Take(r) ==
    CASE r.op = "advance" -> Advance(r.b)
      [] r.op = "agent"   -> AgentHook(r.b)
      [] r.op = "repeat"  -> Repeat(r.b)
      [] r.op = "rex"     -> /\ RexStatus(r.b)
                             /\ IF r.sent THEN delivered' # delivered ELSE delivered' = delivered

TraceNext ==
    /\ k < Len(Trace)
    /\ Take(Trace[k + 1])
    /\ k' = k + 1

TraceDone ==
    /\ k = Len(Trace)
    /\ UNCHANGED tvars

TraceSpec == TraceInit /\ [][TraceNext \/ TraceDone]_tvars
=============================================================================
