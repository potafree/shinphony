// NotifyUI (NR-67): notification tap handling and the agent question panel.
//
// Public entry points only; App wiring (AppDelegate, scene routing, APNs
// callbacks) is NR-99. The tap decision itself stays in ShinRouting — this
// package executes it, decides foreground presentation, and answers
// questions through the panel's `onSend` seam (wired by NR-99 to the
// terminal send the Flutter sheet typed into).
