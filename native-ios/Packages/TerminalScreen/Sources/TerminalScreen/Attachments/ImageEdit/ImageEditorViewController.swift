#if canImport(UIKit)
import PencilKit
import ShinDesign
import ShinFiles
import ShinL10n
import UIKit

public enum ImageEditTool: Int, Sendable, CaseIterable {
    case crop
    case draw
    case cover
    case arrow
    case box

    var title: String {
        switch self {
        case .crop: return L10n.Terminal.toolCrop
        case .draw: return L10n.Terminal.toolDraw
        case .cover: return L10n.Terminal.toolCover
        case .arrow: return L10n.Terminal.toolArrow
        case .box: return L10n.Terminal.toolBox
        }
    }

    var hint: String {
        switch self {
        case .crop: return L10n.Terminal.cropHint
        case .draw: return L10n.Terminal.drawHint
        case .cover: return L10n.Terminal.coverHint
        case .arrow: return L10n.Terminal.arrowHint
        case .box: return L10n.Terminal.boxHint
        }
    }

    /// Tools that paint with the pen ink (so the picker shows) and tools that drag a shape on the image.
    var usesPenInk: Bool { self == .draw || self == .arrow || self == .box }
    var dragsShape: Bool { self == .cover || self == .arrow || self == .box }
}

/// Edit one image before it is uploaded (#758, port of the Dart
/// `ScreenshotEditorPage`): crop by dragging the frame, mark up with
/// PencilKit, cover private areas with an opaque redaction, place arrows and
/// boxes, one undo history for all of them, Cancel and Done in the bar.
/// `onFinish` gets the edited PNG, or nil for Cancel.
@MainActor
public final class ImageEditorViewController: UIViewController, PKCanvasViewDelegate {
    public let componentTheme: ShinTheme
    public let hostName: String
    public private(set) var state: ImageEditState
    public private(set) var tool: ImageEditTool = .crop
    /// The edited image, or nil when the user cancelled. Called once.
    public var onFinish: ((AttachmentInput?) -> Void)?

    public let imageView = UIImageView()
    public let canvasView = PKCanvasView()
    public let cropOverlay = ImageCropOverlayView()
    public let shapeOverlay = ImageShapeOverlayView()
    public let inkPicker: ImageInkPickerView
    public let toolControl: SheetSegmentedControl
    public let hintLabel = UILabel()
    public let errorLabel = UILabel()
    public private(set) lazy var undoButton = ShinIconButton(
        theme: componentTheme, systemImage: "arrow.uturn.backward", label: L10n.Common.undo,
        onTap: { [weak self] in self?.undo() })
    public private(set) lazy var redoButton = ShinIconButton(
        theme: componentTheme, systemImage: "arrow.uturn.forward", label: L10n.Common.redo,
        onTap: { [weak self] in self?.redo() })
    /// #776: a text label, not `arrow.counterclockwise`, which reads as Rotate.
    public private(set) lazy var resetButton = ShinTextAction(
        theme: componentTheme, title: L10n.Common.reset, onTap: { [weak self] in self?.reset() })

    public private(set) var controlsAreStacked = false
    public var selectedInk: ImageEditInk { inkPicker.selectedInk }
    public var selectedWidth: ImageEditLineWidth { inkPicker.selectedWidth }
    private static let historyLimit = 32
    private let name: String
    private let source: ImageEditSource?
    private let initial: ImageEditState
    private var undoStack: [ImageEditState] = []
    private var redoStack: [ImageEditState] = []
    private let stage = UIView()
    private let bar = UIStackView()
    private let actionsRow = UIStackView()
    private var toolHost: ImageToolScrollHost!
    private var barMinHeight: NSLayoutConstraint!
    private var frameConstraints: [[NSLayoutConstraint]] = []
    private var lastImageFrame: CGRect = .zero
    private var syncedDrawing = PKDrawing()
    private var dragHandle: ImageCropHandle?
    private var dragStart: CGRect = .zero
    private var shapeStart: CGPoint?
    private var finished = false

    public init(theme: ShinTheme, data: Data, name: String, hostName: String) {
        componentTheme = theme
        self.name = name
        self.hostName = hostName
        source = try? ImageEditRenderer.decode(data)
        initial = ImageEditState(crop: CGRect(origin: .zero, size: source?.pixelSize ?? .zero))
        state = initial
        toolControl = SheetSegmentedControl(theme: theme, items: ImageEditTool.allCases.map(\.title))
        inkPicker = ImageInkPickerView(theme: theme)
        super.init(nibName: nil, bundle: nil)
        title = L10n.Terminal.editImageTitle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The navigation controller to present, full screen.
    public func makePresentation() -> UINavigationController {
        let navigation = UINavigationController(rootViewController: self)
        navigation.modalPresentationStyle = .fullScreen
        navigation.overrideUserInterfaceStyle = componentTheme.isDark ? .dark : .light
        return navigation
    }

    // MARK: - View

    public override func viewDidLoad() {
        super.viewDidLoad()
        let theme = componentTheme
        view.backgroundColor = theme.groupedListBackground.uiColor
        view.accessibilityIdentifier = "image-editor"
        navigationItem.largeTitleDisplayMode = .never
        let cancel = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.cancel() })
        cancel.accessibilityIdentifier = "image-editor.cancel"
        cancel.tintColor = theme.text.uiColor
        navigationItem.leftBarButtonItem = cancel
        let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.done() })
        done.accessibilityIdentifier = "image-editor.done"
        done.accessibilityHint = L10n.Terminal.uploadsEdited(hostName)
        done.tintColor = theme.accent.uiColor
        done.isEnabled = source != nil
        navigationItem.rightBarButtonItem = done

        stage.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stage)
        imageView.image = source?.image
        imageView.contentMode = .scaleToFill
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = L10n.Terminal.image
        imageView.accessibilityIdentifier = "image-editor.image"
        // The stage keeps its children at the aspect-fit image rect (D2 content layer). They are positioned by
        // explicit leading/top/width/height constraints that never reference the stage's size, so they cannot
        // pin the stage's height and compress the tool / pen / action rows in the bar.
        stage.addSubview(imageView)
        frameConstraints.append(pin(imageView, in: stage))

        canvasView.backgroundColor = .clear
        canvasView.isOpaque = false
        canvasView.drawingPolicy = .anyInput
        canvasView.isScrollEnabled = false
        canvasView.minimumZoomScale = 1
        canvasView.maximumZoomScale = 1
        canvasView.contentInsetAdjustmentBehavior = .never
        // Ink colours are fixed: PencilKit would otherwise adapt them to Dark.
        canvasView.overrideUserInterfaceStyle = .light
        canvasView.delegate = self
        canvasView.accessibilityIdentifier = "image-editor.canvas"
        stage.addSubview(canvasView)
        frameConstraints.append(pin(canvasView, in: stage))

        // Cover / Arrow / Box drag on the shape layer, above the canvas and below the crop frame.
        stage.addSubview(shapeOverlay)
        frameConstraints.append(pin(shapeOverlay, in: stage))
        shapeOverlay.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(shapePanned(_:))))

        stage.addSubview(cropOverlay)
        frameConstraints.append(pin(cropOverlay, in: stage))
        cropOverlay.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(cropPanned(_:))))

        errorLabel.text = ImageEditRules.unreadableMessage
        errorLabel.textColor = theme.textSecondary.uiColor
        errorLabel.numberOfLines = 0
        errorLabel.textAlignment = .center
        errorLabel.isHidden = source != nil
        errorLabel.accessibilityIdentifier = "image-editor.error"
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(errorLabel)

        hintLabel.textColor = theme.textSecondary.uiColor
        hintLabel.numberOfLines = 0
        hintLabel.textAlignment = .center
        hintLabel.accessibilityIdentifier = "image-editor.hint"

        toolControl.selectedSegmentIndex = tool.rawValue
        toolControl.accessibilityIdentifier = "image-editor.tool"
        toolControl.accessibilityLabel = L10n.Terminal.tool
        toolControl.isEnabled = source != nil
        toolControl.addAction(UIAction { [weak self] _ in
            guard let self, let tool = ImageEditTool(rawValue: toolControl.selectedSegmentIndex) else { return }
            selectTool(tool)
        }, for: .valueChanged)
        toolHost = ImageToolScrollHost(control: toolControl)

        inkPicker.onInkChange = { [weak self] _ in self?.syncCanvas() }
        inkPicker.onWidthChange = { [weak self] _ in self?.syncCanvas() }

        undoButton.accessibilityIdentifier = "image-editor.undo"
        redoButton.accessibilityIdentifier = "image-editor.redo"
        resetButton.accessibilityIdentifier = "image-editor.reset"
        for button in [undoButton, redoButton, resetButton] {
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        [undoButton, redoButton, resetButton].forEach(actionsRow.addArrangedSubview)
        // Extra width goes to this spacer, so the three actions stay together at their own size.
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        actionsRow.addArrangedSubview(spacer)
        actionsRow.axis = .horizontal
        actionsRow.alignment = .center
        actionsRow.spacing = CGFloat(ShinSpacing.sm)
        bar.axis = .vertical
        bar.spacing = CGFloat(ShinSpacing.sm)
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.addArrangedSubview(hintLabel)
        bar.addArrangedSubview(toolHost)
        bar.addArrangedSubview(inkPicker)
        bar.addArrangedSubview(actionsRow)
        view.addSubview(bar)

        let guide = view.safeAreaLayoutGuide
        let barWidth = bar.widthAnchor.constraint(equalTo: guide.widthAnchor, constant: -2 * CGFloat(ShinSpacing.lg))
        barWidth.priority = UILayoutPriority(999)
        // The bar's height comes from its rows (the tool host and the pen picker are plain stacks with no
        // intrinsic size), so state it explicitly instead of leaving the solver free to compress the rows.
        barMinHeight = bar.heightAnchor.constraint(greaterThanOrEqualToConstant: 0)
        barMinHeight.isActive = true
        NSLayoutConstraint.activate([
            stage.topAnchor.constraint(equalTo: guide.topAnchor, constant: CGFloat(ShinSpacing.lg)),
            stage.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: CGFloat(ShinSpacing.xl)),
            stage.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -CGFloat(ShinSpacing.xl)),
            stage.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -CGFloat(ShinSpacing.lg)),
            bar.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            bar.widthAnchor.constraint(lessThanOrEqualToConstant: CGFloat(ShinLayout.readableWidth)),
            barWidth,
            bar.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -CGFloat(ShinSpacing.md)),
            errorLabel.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
            errorLabel.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
            errorLabel.trailingAnchor.constraint(equalTo: stage.trailingAnchor)
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
            (self: ImageEditorViewController, _: UITraitCollection) in
            self.refreshFonts()
        }
        refreshFonts()
        refresh()
    }

    private func refreshFonts() {
        let category = traitCollection.preferredContentSizeCategory
        hintLabel.font = ShinTypography.font(for: .footnote, category: category)
        errorLabel.font = ShinTypography.font(for: .body, category: category)
        toolControl.refreshFont(for: category)
        inkPicker.refreshFont(for: category)
        arrangeControls()
        toolHost?.setNeedsLayout()
        updateBarHeight()
    }

    /// The bar is always stacked: the tool switch keeps its own full-width row (five tools would not fit beside the
    /// actions), then the pen options when the tool paints, then the undo/redo/reset row. At accessibility sizes the
    /// action glyphs follow Dynamic Type up to XXXL, so they stay inside their 44 pt targets.
    private func arrangeControls() {
        let category = traitCollection.preferredContentSizeCategory
        controlsAreStacked = category.isAccessibilityCategory
        // Largest non-accessibility size: the glyph then still fits the 44 pt target.
        let cap = UIContentSizeCategory.extraExtraExtraLarge
        let glyphCategory = category > cap ? cap : category
        for button in [undoButton, redoButton, resetButton] { button.setContentSizeCategory(glyphCategory) }
    }

    public override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        // The page's category, in case a trait override arrived without a change callback (hosted page).
        if controlsAreStacked != traitCollection.preferredContentSizeCategory.isAccessibilityCategory {
            refreshFonts()
        }
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateBarHeight()
        layoutImage()
    }

    private func updateBarHeight() {
        let width = min(CGFloat(ShinLayout.readableWidth), max(0, view.bounds.width - 2 * CGFloat(ShinSpacing.lg)))
        guard width > 0 else { return }
        // The bar's own `systemLayoutSizeFitting` drops a nested stack's height, so add the visible rows up.
        var fitted: CGFloat = 0
        var count = 0
        for row in bar.arrangedSubviews where !row.isHidden {
            fitted += row.systemLayoutSizeFitting(
                CGSize(width: width, height: 0),
                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
            count += 1
        }
        if count > 1 { fitted += bar.spacing * CGFloat(count - 1) }
        if abs(barMinHeight.constant - fitted) > 0.5 { barMinHeight.constant = fitted }
    }

    /// Pins `view` into `container` at an absolute rect, without referencing the container's size.
    private func pin(_ view: UIView, in container: UIView) -> [NSLayoutConstraint] {
        view.translatesAutoresizingMaskIntoConstraints = false
        let constraints = [
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.widthAnchor.constraint(equalToConstant: 0),
            view.heightAnchor.constraint(equalToConstant: 0),
        ]
        NSLayoutConstraint.activate(constraints)
        return constraints
    }

    /// The image aspect-fit in the stage; canvas, shape layer and crop overlay sit exactly on it.
    private func layoutImage() {
        guard let source, source.pixelSize.width > 0, stage.bounds.width > 0, stage.bounds.height > 0 else { return }
        let pixels = source.pixelSize
        let scale = min(stage.bounds.width / pixels.width, stage.bounds.height / pixels.height)
        let size = CGSize(width: (pixels.width * scale).rounded(), height: (pixels.height * scale).rounded())
        let frame = CGRect(
            x: ((stage.bounds.width - size.width) / 2).rounded(),
            y: ((stage.bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
        guard lastImageFrame != frame else { return }
        lastImageFrame = frame
        for constraints in frameConstraints {
            constraints[0].constant = frame.minX
            constraints[1].constant = frame.minY
            constraints[2].constant = frame.width
            constraints[3].constant = frame.height
        }
        canvasView.contentSize = size
        syncCanvas()
        syncCropFrame()
        syncShapes()
    }

    private var displaySize: CGSize { imageView.bounds.size }

    private var displayScale: CGFloat {
        guard let source, source.pixelSize.width > 0 else { return 1 }
        return displaySize.width / source.pixelSize.width
    }

    private func syncCropFrame() {
        guard let source else { return }
        cropOverlay.cropFrame = ImageCropGeometry.displayRect(
            state.crop, source: source.pixelSize, display: displaySize)
    }

    private func syncCanvas() {
        let scale = displayScale
        guard scale > 0 else { return }
        let shown = state.drawing.transformed(using: CGAffineTransform(scaleX: scale, y: scale))
        syncedDrawing = shown
        canvasView.drawing = shown
        canvasView.tool = PKInkingTool(
            .pen, color: inkPicker.selectedInk.color, width: inkPicker.selectedWidth.points)
    }

    /// The committed Cover / Arrow / Box markup in display points over the image.
    private func syncShapes() {
        let scale = displayScale
        guard scale > 0 else { return }
        shapeOverlay.covers = state.covers.map {
            CGRect(x: $0.minX * scale, y: $0.minY * scale, width: $0.width * scale, height: $0.height * scale)
        }
        shapeOverlay.arrows = state.arrows.map {
            ImageEditArrow(
                start: CGPoint(x: $0.start.x * scale, y: $0.start.y * scale),
                end: CGPoint(x: $0.end.x * scale, y: $0.end.y * scale),
                ink: $0.ink, width: $0.width * scale)
        }
        shapeOverlay.boxes = state.boxes.map {
            ImageEditBox(
                rect: CGRect(
                    x: $0.rect.minX * scale, y: $0.rect.minY * scale,
                    width: $0.rect.width * scale, height: $0.rect.height * scale),
                ink: $0.ink, width: $0.width * scale)
        }
    }

    private func refresh() {
        guard isViewLoaded else { return }
        undoButton.isEnabled = !undoStack.isEmpty
        redoButton.isEnabled = !redoStack.isEmpty
        resetButton.isEnabled = source != nil && state != initial
        hintLabel.text = source == nil ? nil : tool.hint
        hintLabel.isHidden = source == nil
        toolControl.selectedSegmentIndex = tool.rawValue
        let hasImage = source != nil
        canvasView.isUserInteractionEnabled = tool == .draw && hasImage
        cropOverlay.isUserInteractionEnabled = tool == .crop && hasImage
        cropOverlay.showsHandles = tool == .crop
        cropOverlay.isHidden = !hasImage
        shapeOverlay.isUserInteractionEnabled = tool.dragsShape && hasImage
        shapeOverlay.isHidden = !hasImage
        inkPicker.isHidden = !tool.usesPenInk
        inkPicker.isEnabled = hasImage
        updateBarHeight()
        syncCropFrame()
        syncCanvas()
        syncShapes()
    }

    // MARK: - Edits (also the test seams)

    public func selectTool(_ tool: ImageEditTool) {
        self.tool = tool
        shapeStart = nil
        shapeOverlay.preview = nil
        refresh()
    }

    public func selectInk(_ ink: ImageEditInk) {
        inkPicker.set(ink: ink)
        syncCanvas()
    }

    public func selectWidth(_ width: ImageEditLineWidth) {
        inkPicker.set(width: width)
        syncCanvas()
    }

    /// Sets the crop (source pixels) as one undoable step.
    public func applyCrop(_ crop: CGRect) {
        guard source != nil, crop != state.crop else { return }
        change(state.with(crop: crop))
    }

    /// Adds a stroke given in source pixels as one undoable step.
    public func addStroke(_ stroke: PKStroke) {
        guard source != nil else { return }
        change(state.with(drawing: PKDrawing(strokes: state.drawing.strokes + [stroke])))
    }

    /// Adds an opaque redaction rectangle in source pixels as one undoable step (#773).
    public func addCover(_ rect: CGRect) {
        guard source != nil, rect.width >= 1, rect.height >= 1 else { return }
        change(state.with(covers: state.covers + [rect]))
    }

    /// Adds an arrow in source pixels as one undoable step (#773).
    public func addArrow(_ arrow: ImageEditArrow) {
        guard source != nil else { return }
        change(state.with(arrows: state.arrows + [arrow]))
    }

    /// Adds a rectangle outline in source pixels as one undoable step (#773).
    public func addBox(_ box: ImageEditBox) {
        guard source != nil, box.rect.width >= 1, box.rect.height >= 1 else { return }
        change(state.with(boxes: state.boxes + [box]))
    }

    public func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(state)
        state = previous
        refresh()
    }

    public func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(state)
        state = next
        refresh()
    }

    /// Back to the image as it was opened, as one undoable step.
    public func reset() {
        guard state != initial else { return }
        change(initial)
    }

    private func change(_ next: ImageEditState) {
        undoStack.append(state)
        if undoStack.count > Self.historyLimit { undoStack.removeFirst() }
        redoStack.removeAll()
        state = next
        refresh()
    }

    public func cancel() {
        finish(nil)
    }

    public func done() {
        guard let source, !finished else { return }
        do {
            let data = try ImageEditRenderer.export(source, state: state)
            finish(AttachmentInput(data: data, name: ImageEditRules.editedName(for: name), mimeType: "image/png"))
        } catch {
            errorLabel.text = L10n.Terminal.prepareFailed
            errorLabel.isHidden = false
            UIAccessibility.post(notification: .announcement, argument: errorLabel.text)
        }
    }

    private func finish(_ result: AttachmentInput?) {
        guard !finished else { return }
        finished = true
        onFinish?(result)
    }

    // MARK: - Drawing

    public func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        // Our own assignment also lands here: only a drawing the user changed is a new step.
        guard tool == .draw, canvasView.drawing != syncedDrawing else { return }
        let scale = displayScale
        guard scale > 0 else { return }
        syncedDrawing = canvasView.drawing
        let inPixels = canvasView.drawing.transformed(using: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
        undoStack.append(state)
        if undoStack.count > Self.historyLimit { undoStack.removeFirst() }
        redoStack.removeAll()
        state.drawing = inPixels
        undoButton.isEnabled = true
        redoButton.isEnabled = false
        resetButton.isEnabled = state != initial
    }

    // MARK: - Cover / Arrow / Box drag

    @objc private func shapePanned(_ gesture: UIPanGestureRecognizer) {
        guard shapeOverlay.isUserInteractionEnabled else { return }
        let point = clamped(gesture.location(in: shapeOverlay))
        switch gesture.state {
        case .began:
            shapeStart = point
            updatePreview(to: point)
        case .changed:
            updatePreview(to: point)
        case .ended:
            commitShape(to: point)
            shapeStart = nil
            shapeOverlay.preview = nil
        default:
            shapeStart = nil
            shapeOverlay.preview = nil
        }
    }

    private func updatePreview(to point: CGPoint) {
        guard let start = shapeStart else { return }
        switch tool {
        case .cover:
            let rect = displayRect(from: start, to: point)
            shapeOverlay.preview = rect.width >= 1 && rect.height >= 1 ? .cover(rect) : nil
        case .box:
            let rect = displayRect(from: start, to: point)
            shapeOverlay.preview = rect.width >= 1 && rect.height >= 1
                ? .box(rect, ink: selectedInk, width: selectedWidth.points) : nil
        case .arrow:
            shapeOverlay.preview = .arrow(
                start: start, end: point, ink: selectedInk, width: selectedWidth.points)
        default:
            shapeOverlay.preview = nil
        }
    }

    private func commitShape(to point: CGPoint) {
        guard let start = shapeStart else { return }
        let scale = displayScale
        guard scale > 0 else { return }
        let sourceWidth = selectedWidth.points / scale
        switch tool {
        case .cover:
            addCover(sourceRect(displayRect(from: start, to: point)))
        case .box:
            addBox(ImageEditBox(
                rect: sourceRect(displayRect(from: start, to: point)), ink: selectedInk, width: sourceWidth))
        case .arrow:
            let from = sourcePoint(start), to = sourcePoint(point)
            guard hypot(to.x - from.x, to.y - from.y) >= 2 else { return }
            addArrow(ImageEditArrow(start: from, end: to, ink: selectedInk, width: sourceWidth))
        default:
            break
        }
    }

    private func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(point.x, 0), shapeOverlay.bounds.width),
            y: min(max(point.y, 0), shapeOverlay.bounds.height))
    }

    private func displayRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            .intersection(shapeOverlay.bounds)
    }

    private func sourceRect(_ display: CGRect) -> CGRect {
        let scale = displayScale
        guard scale > 0 else { return .zero }
        return CGRect(
            x: display.minX / scale, y: display.minY / scale,
            width: display.width / scale, height: display.height / scale)
    }

    private func sourcePoint(_ display: CGPoint) -> CGPoint {
        let scale = displayScale
        guard scale > 0 else { return .zero }
        return CGPoint(x: display.x / scale, y: display.y / scale)
    }

    // MARK: - Crop drag

    @objc private func cropPanned(_ gesture: UIPanGestureRecognizer) {
        guard let source, tool == .crop else { return }
        switch gesture.state {
        case .began:
            let start = gesture.location(in: cropOverlay)
            let translation = gesture.translation(in: cropOverlay)
            // The pan is recognised after some movement: test the handle where the finger went down.
            let origin = CGPoint(x: start.x - translation.x, y: start.y - translation.y)
            dragHandle = ImageCropGeometry.handle(at: origin, frame: cropOverlay.cropFrame)
            dragStart = cropOverlay.cropFrame
        case .changed:
            guard let dragHandle else { return }
            cropOverlay.cropFrame = ImageCropGeometry.resize(
                dragStart, handle: dragHandle, delta: gesture.translation(in: cropOverlay), bounds: displaySize)
        case .ended:
            guard dragHandle != nil else { return }
            dragHandle = nil
            // One drag is one history step.
            applyCrop(ImageCropGeometry.sourceRect(
                cropOverlay.cropFrame, source: source.pixelSize, display: displaySize))
            syncCropFrame()
        default:
            dragHandle = nil
            syncCropFrame()
        }
    }
}
#endif
