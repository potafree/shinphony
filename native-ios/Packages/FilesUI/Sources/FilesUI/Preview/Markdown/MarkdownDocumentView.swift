import ShinL10n
#if canImport(UIKit)
import Foundation
import ShinDesign
import ShinMarkdown
import UIKit

typealias MDBlock = ShinMarkdown.MarkdownBlock

/// The Markdown preview card: one self-sizing collection view row per top-level block (lists one per item), so only
/// the rows on screen have cells.
@MainActor
final class MarkdownDocumentView: UIView {
    struct Row {
        let block: MDBlock
        let spacingBefore: CGFloat
        let digits: Int
    }

    private struct RowID: Hashable {
        let generation: Int
        let index: Int
    }

    let theme: ShinTheme
    private(set) var collectionView: UICollectionView!
    var onCopyCode: ((String) -> Void)?
    var onOpenLink: ((URL) -> Void)?
    var onExpandMermaid: ((String, MermaidDiagram) -> Void)?
    let mermaidCache = MermaidLayoutCache()
    private(set) var document = MarkdownDocument()
    private(set) var rows: [Row] = []
    private(set) var category: UIContentSizeCategory = .large
    private var generation = 0
    private var dataSource: UICollectionViewDiffableDataSource<Int, RowID>!

    var blockCount: Int { rows.count }
    var renderedBlockCount: Int { collectionView.visibleCells.count }

    init(theme: ShinTheme) {
        self.theme = theme
        super.init(frame: .zero)
        backgroundColor = theme.raised.uiColor
        layer.cornerRadius = ShinRadius.cardContinuous
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5
        layer.borderColor = theme.cardBorder.uiColor.cgColor
        clipsToBounds = true
        accessibilityIdentifier = "preview.markdown"
        accessibilityLabel = L10n.Files.markdownPreview

        let layout = UICollectionViewCompositionalLayout { [weak self] _, environment in
            self?.section(environment)
        }
        let collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collection.backgroundColor = .clear
        collection.allowsSelection = false
        collection.alwaysBounceVertical = true
        collection.contentInsetAdjustmentBehavior = .never
        collection.accessibilityIdentifier = "preview.markdown.blocks"
        collectionView = collection
        NSLayoutConstraint.activate(markdownPin(collection, in: self))
        configureDataSource()
    }

    required init?(coder: NSCoder) { fatalError() }

    func apply(_ document: MarkdownDocument, category: UIContentSizeCategory) {
        self.document = document
        self.category = category
        rows = Self.rows(for: document)
        generation += 1
        var snapshot = NSDiffableDataSourceSnapshot<Int, RowID>()
        snapshot.appendSections([0])
        let current = generation
        snapshot.appendItems((0 ..< rows.count).map { RowID(generation: current, index: $0) })
        dataSource.applySnapshotUsingReloadData(snapshot)
        collectionView.collectionViewLayout.invalidateLayout()
        collectionView.setContentOffset(.zero, animated: false)
    }

    func renderedCells() -> [UICollectionViewCell] {
        collectionView.layoutIfNeeded()
        return collectionView.indexPathsForVisibleItems.sorted().compactMap { collectionView.cellForItem(at: $0) }
    }

    static func rows(for document: MarkdownDocument) -> [Row] {
        var rows: [Row] = []
        for block in document.blocks {
            let gap: CGFloat
            switch block {
            case .heading(let level, _): gap = CGFloat(level <= 2 ? ShinSpacing.xl : ShinSpacing.lg)
            default: gap = CGFloat(ShinSpacing.md)
            }
            if case .list(let ordered, let start, let items) = block {
                let digits = String(start + max(0, items.count - 1)).count
                for (index, item) in items.enumerated() {
                    rows.append(Row(
                        block: .list(ordered: ordered, start: start + index, items: [item]),
                        spacingBefore: rows.isEmpty ? 0 : (index == 0 ? gap : CGFloat(ShinSpacing.xs)),
                        digits: digits))
                }
            } else {
                rows.append(Row(block: block, spacingBefore: rows.isEmpty ? 0 : gap, digits: 1))
            }
        }
        return rows
    }

    private func section(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(64))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        let width = environment.container.effectiveContentSize.width
        let bodyScale = ShinTypography.font(for: .body, category: category).pointSize / CGFloat(ShinTypography.spec(.body).baseSize)
        let readable = CGFloat(ShinLayout.readableWidth) * max(1, bodyScale)
        let pad = CGFloat(ShinSpacing.lg)
        let inset = CGFloat(category.isAccessibilityCategory ? ShinSpacing.md : ShinSpacing.lg)
        let side = max(inset, floor((width - readable) / 2))
        section.contentInsets = NSDirectionalEdgeInsets(top: pad, leading: side, bottom: pad, trailing: side)
        return section
    }

    private func context() -> MarkdownRenderContext {
        MarkdownRenderContext(
            theme: theme, category: category, textColor: theme.text,
            openLink: { [weak self] url in self?.onOpenLink?(url) },
            copyCode: { [weak self] code in self?.onCopyCode?(code) },
            mermaidLayout: { [weak self] code in
                guard let self else { return nil }
                return self.mermaidCache.layout(code, category: self.category)
            },
            expandMermaid: { [weak self] code, diagram in self?.onExpandMermaid?(code, diagram) })
    }

    private func configureDataSource() {
        typealias Registration<Cell: UICollectionViewCell> = UICollectionView.CellRegistration<Cell, Row>
        let heading = Registration<MarkdownHeadingCell> { [weak self] cell, _, row in
            guard let self, case .heading(let level, let inlines) = row.block else { return }
            cell.configure(level: level, inlines: inlines, context: self.context())
            cell.setSpacingBefore(row.spacingBefore)
        }
        let paragraph = Registration<MarkdownParagraphCell> { [weak self] cell, _, row in
            guard let self, case .paragraph(let inlines) = row.block else { return }
            cell.configure(inlines, context: self.context())
            cell.setSpacingBefore(row.spacingBefore)
        }
        let list = Registration<MarkdownListCell> { [weak self] cell, _, row in
            guard let self, case .list(let ordered, let start, let items) = row.block else { return }
            cell.configure(ordered: ordered, start: start, items: items, digits: row.digits, context: self.context())
            cell.setSpacingBefore(row.spacingBefore)
        }
        let quote = Registration<MarkdownQuoteCalloutCell> { [weak self] cell, _, row in
            guard let self else { return }
            switch row.block {
            case .blockquote(let blocks): cell.configure(kind: nil, blocks: blocks, context: self.context())
            case .callout(let kind, let blocks): cell.configure(kind: kind, blocks: blocks, context: self.context())
            default: return
            }
            cell.setSpacingBefore(row.spacingBefore)
        }
        let code = Registration<MarkdownCodeBlockCell> { [weak self] cell, _, row in
            guard let self, case .codeBlock(let language, let text) = row.block else { return }
            cell.configure(language: language, code: text, isMermaid: row.block.isMermaid, context: self.context())
            cell.setSpacingBefore(row.spacingBefore)
        }
        let table = Registration<MarkdownTableCell> { [weak self] cell, _, row in
            guard let self, case .table(let alignments, let headers, let rows) = row.block else { return }
            cell.configure(alignments: alignments, headers: headers, rows: rows, context: self.context())
            cell.setSpacingBefore(row.spacingBefore)
        }
        let rule = Registration<MarkdownRuleCell> { [weak self] cell, _, row in
            guard let self else { return }
            cell.configure(context: self.context())
            cell.setSpacingBefore(row.spacingBefore)
        }
        dataSource = UICollectionViewDiffableDataSource<Int, RowID>(collectionView: collectionView) {
            [weak self] collectionView, indexPath, id in
            guard let self, id.index < self.rows.count else { return nil }
            let row = self.rows[id.index]
            switch row.block {
            case .heading: return collectionView.dequeueConfiguredReusableCell(using: heading, for: indexPath, item: row)
            case .paragraph: return collectionView.dequeueConfiguredReusableCell(using: paragraph, for: indexPath, item: row)
            case .list: return collectionView.dequeueConfiguredReusableCell(using: list, for: indexPath, item: row)
            case .blockquote, .callout:
                return collectionView.dequeueConfiguredReusableCell(using: quote, for: indexPath, item: row)
            case .codeBlock: return collectionView.dequeueConfiguredReusableCell(using: code, for: indexPath, item: row)
            case .table: return collectionView.dequeueConfiguredReusableCell(using: table, for: indexPath, item: row)
            case .thematicBreak: return collectionView.dequeueConfiguredReusableCell(using: rule, for: indexPath, item: row)
            }
        }
    }
}
#endif
