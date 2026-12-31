#if canImport(UIKit)
import ShinDesign
import UIKit

/// The CPU card's 30-pt sparkline (#884 PR 2B): a stroked `CAShapeLayer` line over a 10% area fill, 0...100 %.
/// Reduce Motion turns the implicit layer animations off, so a new tick redraws without the path sliding.
@MainActor
public final class HostMonitorSparklineView: UIView {
    public static let height: CGFloat = 30
    /// About three minutes of 3 s ticks.
    public static let maxSamples = 60

    public let lineLayer = CAShapeLayer()
    public let areaLayer = CAShapeLayer()
    public private(set) var samples: [Double] = []

    public override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = false
        isUserInteractionEnabled = false
        for layer in [areaLayer, lineLayer] {
            layer.fillColor = nil
            self.layer.addSublayer(layer)
        }
        areaLayer.lineWidth = 0
        lineLayer.fillColor = nil
        lineLayer.lineWidth = 1.5
        lineLayer.lineJoin = .round
        lineLayer.lineCap = .round
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: Self.height)
    }

    /// Replaces the samples (percent, `0...100`) and the ink.
    public func update(samples: [Double], ink: UIColor) {
        self.samples = Array(samples.suffix(Self.maxSamples))
        apply(ink: ink)
    }

    private func apply(ink: UIColor) {
        let work = { [self] in
            lineLayer.strokeColor = ink.cgColor
            areaLayer.fillColor = ink.withAlphaComponent(0.10).cgColor
            rebuildPaths()
        }
        if UIAccessibility.isReduceMotionEnabled {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            work()
            CATransaction.commit()
        } else {
            work()
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lineLayer.frame = bounds
        areaLayer.frame = bounds
        rebuildPaths()
        CATransaction.commit()
    }

    private func rebuildPaths() {
        let rect = bounds.insetBy(dx: 0, dy: 2)
        guard rect.width > 0, rect.height > 0 else { return }
        let line = UIBezierPath()
        // A single sample (or none) is a flat baseline at its value, so the card never looks empty.
        let values = samples.count >= 2 ? samples : [samples.first ?? 0, samples.first ?? 0]
        let step = rect.width / CGFloat(values.count - 1)
        var points: [CGPoint] = []
        for (index, value) in values.enumerated() {
            let fraction = CGFloat(min(100, max(0, value)) / 100)
            points.append(CGPoint(x: rect.minX + step * CGFloat(index), y: rect.maxY - rect.height * fraction))
        }
        line.move(to: points[0])
        for point in points.dropFirst() { line.addLine(to: point) }
        let area = UIBezierPath(cgPath: line.cgPath)
        area.addLine(to: CGPoint(x: points[points.count - 1].x, y: rect.maxY))
        area.addLine(to: CGPoint(x: points[0].x, y: rect.maxY))
        area.close()
        lineLayer.path = line.cgPath
        areaLayer.path = area.cgPath
    }
}
#endif
