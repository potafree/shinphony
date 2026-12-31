import Foundation

struct G3Mockup: Sendable, Hashable {
    let scene: String
    let deviceName: String
    let themeName: String
    let fileName: String
    let width: Double
    let height: Double
}

enum G3ExampleData {
    static let user = "alex"
    static let macMiniHost = "192.0.2.10"
    static let devboxHost = "192.0.2.20"
}

enum G3Catalog {
    static let flutterMockups: [G3Mockup] = [
        G3Mockup(scene: "flutter-home", deviceName: "iphone", themeName: "shinphony-dark", fileName: "flutter-home-iphone-shinphony-dark.png", width: 390, height: 844),
        G3Mockup(scene: "flutter-home", deviceName: "iphone", themeName: "solarized-light", fileName: "flutter-home-iphone-solarized-light.png", width: 390, height: 844),
        G3Mockup(scene: "flutter-home", deviceName: "ipad", themeName: "shinphony-dark", fileName: "flutter-home-ipad-shinphony-dark.png", width: 1180, height: 820),
        G3Mockup(scene: "flutter-home", deviceName: "ipad", themeName: "solarized-light", fileName: "flutter-home-ipad-solarized-light.png", width: 1180, height: 820),
    ]

    static let nativeMockups: [G3Mockup] = [
        G3Mockup(scene: "one-list-a", deviceName: "iphone", themeName: "shinphony-dark", fileName: "one-list-a-iphone-shinphony-dark.png", width: 390, height: 844),
        G3Mockup(scene: "one-list-a", deviceName: "iphone", themeName: "solarized-light", fileName: "one-list-a-iphone-solarized-light.png", width: 390, height: 844),
        G3Mockup(scene: "one-list-a", deviceName: "ipad", themeName: "shinphony-dark", fileName: "one-list-a-ipad-shinphony-dark.png", width: 1180, height: 820),
        G3Mockup(scene: "one-list-a", deviceName: "ipad", themeName: "solarized-light", fileName: "one-list-a-ipad-solarized-light.png", width: 1180, height: 820),
        G3Mockup(scene: "one-list-b", deviceName: "iphone", themeName: "shinphony-dark", fileName: "one-list-b-iphone-shinphony-dark.png", width: 390, height: 844),
        G3Mockup(scene: "one-list-b", deviceName: "iphone", themeName: "solarized-light", fileName: "one-list-b-iphone-solarized-light.png", width: 390, height: 844),
        G3Mockup(scene: "one-list-b", deviceName: "ipad", themeName: "shinphony-dark", fileName: "one-list-b-ipad-shinphony-dark.png", width: 1180, height: 820),
        G3Mockup(scene: "one-list-b", deviceName: "ipad", themeName: "solarized-light", fileName: "one-list-b-ipad-solarized-light.png", width: 1180, height: 820),
        G3Mockup(scene: "terminal-page", deviceName: "iphone", themeName: "shinphony-dark", fileName: "terminal-page-iphone-shinphony-dark.png", width: 390, height: 844),
        G3Mockup(scene: "terminal-page", deviceName: "ipad", themeName: "shinphony-dark", fileName: "terminal-page-ipad-shinphony-dark.png", width: 1180, height: 820),
    ]

    static var allMockups: [G3Mockup] { flutterMockups + nativeMockups }
}
