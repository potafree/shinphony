#if os(iOS)
import Foundation

/// NR-49a item 8: marked text reaches `TerminalRenderer.setMarkedText`.
/// The renderer belongs to the render loop's queue, so the change is handed
/// to `RenderLoop.updateRenderer` (runs before the next frame, last one
/// wins); the main thread never waits for the loop.
extension TerminalView {
    func drawMarkedTextWithRenderer(_ placement: MarkedTextPlacement?) {
        let text = placement?.text, col = placement?.col ?? 0, row = placement?.row ?? 0
        guard let loop = renderLoop else {
            renderer.setMarkedText(text, col: col, row: row)
            return
        }
        loop.updateRenderer { $0.setMarkedText(text, col: col, row: row) }
    }
}
#endif
