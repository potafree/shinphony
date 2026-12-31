import ShinL10n
#if canImport(UIKit)
import UIKit

/// A `UITextView` with a keyboard-language memory bucket (#906 §2.3). `textInputContextIdentifier` is read-only on
/// `UIResponder`, so a subclass is the only public way to give a text view one.
public final class ShinContextTextView: UITextView {
    public var inputContext: ShinTextInputContext?

    override public var textInputContextIdentifier: String? { inputContext?.rawValue }

    public convenience init(inputContext: ShinTextInputContext?, usingTextLayoutManager: Bool = true) {
        self.init(usingTextLayoutManager: usingTextLayoutManager)
        self.inputContext = inputContext
    }
}

/// A single-line `UITextField` that names its keyboard memory bucket (#906 §2.2): a drop-in for `UITextField()`.
public final class ShinContextTextField: UITextField {
    public var inputContext: ShinTextInputContext?

    override public var textInputContextIdentifier: String? { inputContext?.rawValue }

    public convenience init(inputContext: ShinTextInputContext?) {
        self.init(frame: .zero)
        self.inputContext = inputContext
    }
}

/// A `UISearchTextField` that keeps the general search/naming keyboard memory by default (#906 §2.3).
public final class ShinContextSearchTextField: UISearchTextField {
    public var inputContext: ShinTextInputContext? = .searchAndNaming

    override public var textInputContextIdentifier: String? { inputContext?.rawValue }
}
#endif
