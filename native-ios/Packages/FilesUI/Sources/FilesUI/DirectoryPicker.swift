#if canImport(UIKit)
import UIKit

public enum DirectoryPicker {
    @MainActor
    public static func present(
        from: UIViewController,
        server: DirectoryPickerServer,
        start: String?,
        options: DirectoryPickerOptions = DirectoryPickerOptions(),
        completion: @escaping (String?) -> Void
    ) {
        let model = DirectoryPickerModel(server: server, options: options)
        let root = DirectoryPickerViewController(model: model, theme: options.theme, startPath: start, onFinish: completion)
        let navigation = UINavigationController(rootViewController: root)
        navigation.modalPresentationStyle = .formSheet
        navigation.preferredContentSize = CGSize(width: 540, height: 620)
        from.present(navigation, animated: true)
    }
}
#endif
