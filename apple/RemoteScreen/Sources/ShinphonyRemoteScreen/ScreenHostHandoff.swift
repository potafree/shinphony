import Foundation

/// `shinphony://screen-host/start?v=1&token=<64 hex>&nonce=<16 hex>`: the
/// client hands its token to the host with `open -g` over SSH
/// (spec/engine-c.md › Trust and transport).
public enum ScreenHostHandoff {
  public static func parse(_ url: URL) -> (token: String, nonce: String)? {
    guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
          c.scheme == "shinphony", c.host == "screen-host", c.path == "/start",
          let items = c.queryItems, items.count == 3 else { return nil }
    var values: [String: String] = [:]
    for item in items {
      guard values[item.name] == nil, let value = item.value else { return nil }
      values[item.name] = value
    }
    guard values["v"] == "1", let token = values["token"], let nonce = values["nonce"],
          isHex(token, count: 64), isHex(nonce, count: 16) else { return nil }
    return (token, nonce)
  }

  static func isHex(_ s: String, count: Int) -> Bool {
    s.utf8.count == count && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
  }
}
