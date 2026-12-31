--------------------------- MODULE TraceCheck_TapTabs ---------------------------
(***************************************************************************)
(* A recorded trace-v1 bundle as one behaviour of TapTabs (pattern:        *)
(* TraceCheck_LiveActivity). Steps (tool/trace_to_tla.py):                 *)
(*   [op |-> "hookupdate"]             route binaryChanged (HookUpdate)    *)
(*   [op |-> "arrive", pane, src]      tap.* (Arrive)                      *)
(*   [op |-> "conn", pane, up, tab?]   before a decide: the pane's tabs    *)
(*                                     down, or tab `tab` up (Connect and  *)
(*                                     Drop moves of the model)            *)
(*   [op |-> "decide", front?]         decide.front_* (TRUE) or            *)
(*                                     decide.session (FALSE) (Decide)     *)
(*   [op |-> "open", new?, tab?, resolved?]  execute.opened: data.tab.id   *)
(*                                     is a new tab (new) or tab `tab`     *)
(*                                     (Open)                              *)
(* The tap is always the latest one (taps are recorded one at a time).    *)
(***************************************************************************)
EXTENDS TapTabs

CONSTANT Trace

VARIABLE k

tvars == <<vars, k>>

TraceInit == Init /\ k = 0

Last == Len(taps)

Conn(r) ==
    /\ tabs' = [i \in DOMAIN tabs |->
                  IF tabs[i].pane # r.pane THEN tabs[i]
                  ELSE IF r.up THEN (IF i = r.tab THEN [tabs[i] EXCEPT !.connected = TRUE] ELSE tabs[i])
                  ELSE [tabs[i] EXCEPT !.connected = FALSE]]
    /\ r.up => r.tab \in TabsOn(r.pane)
    /\ UNCHANGED <<taps, pushBusy, hook>>

Pinned(r, t) ==
    /\ "new" \in DOMAIN r =>
         IF r.new THEN Len(tabs') = Len(tabs) + 1 /\ r.tab = Len(tabs')
         ELSE /\ Len(tabs') = Len(tabs)
              /\ r.tab \in DOMAIN tabs
              /\ tabs'[r.tab].lastEvt = t

OpenAs(r) ==
    LET t == Last IN
    /\ taps[t].phase = "open"
    /\ \/ /\ taps[t].pane \in TmuxPanes
          /\ OpenTmux(t)
       \/ /\ taps[t].pane \in HcPanes
          /\ \E res \in BOOLEAN :
               /\ "resolved" \in DOMAIN r => res = r.resolved
               /\ OpenHc(t, res)
    /\ Done(t)
    /\ UNCHANGED hook
    /\ Pinned(r, t)

Take(r) ==
    CASE r.op = "hookupdate" -> HookUpdate
      [] r.op = "arrive"     -> Arrive(r.pane, r.src)
      [] r.op = "conn"       -> Conn(r)
      [] r.op = "decide"     -> /\ Decide(Last)
                                /\ "front" \in DOMAIN r => ((taps'[Last].phase = "done") = r.front)
      [] r.op = "open"       -> OpenAs(r)

TraceNext ==
    /\ k < Len(Trace)
    /\ Take(Trace[k + 1])
    /\ k' = k + 1

TraceDone ==
    /\ k = Len(Trace)
    /\ UNCHANGED tvars

TraceSpec == TraceInit /\ [][TraceNext \/ TraceDone]_tvars
=============================================================================
