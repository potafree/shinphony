/// The fill of a swipe action that is not destructive (Rename, Stage, Unstage). The system draws the title in white,
/// so the fill is one neutral grey that keeps white text above 4.5:1 in every theme. It replaces `accent`, which is
/// white in the Dark app appearance and made those titles white on white (F4, B8/B11).
public extension ShinTheme {
    var swipeNeutral: ShinColor { ShinColor(hex: 0x636366) }
}
