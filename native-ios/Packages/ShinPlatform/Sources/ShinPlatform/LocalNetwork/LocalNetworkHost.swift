/// Whether connecting to `host` needs a Local Network probe first:
/// RFC1918 and link-local IPv4, IPv6 unique-local and link-local, `.local`
/// names, and bare single-label hostnames. Loopback and public addresses
/// never need one.
public func isLocalNetworkHost(_ host: String) -> Bool {
    var value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !value.isEmpty else { return false }
    if value.hasPrefix("["), value.hasSuffix("]") {
        value = String(value.dropFirst().dropLast())
    }
    if let zone = value.firstIndex(of: "%") {
        value = String(value[..<zone])
    }
    if value.hasSuffix(".") { value.removeLast() }
    guard !value.isEmpty else { return false }

    if value.contains(":") {
        return ipv6Groups(value).map(isLocalIPv6Groups) ?? false
    }
    if value.contains(".") {
        if let octets = ipv4Octets(value) {
            return isLocalIPv4Octets(octets)
        }
        if looksLikeIPv4(value) { return false }
        return value.hasSuffix(".local") && isValidHostname(value)
    }
    if value == "localhost" { return false }
    return isValidSingleLabel(value)
}

private func looksLikeIPv4(_ value: String) -> Bool {
    value.allSatisfy { $0.isNumber || $0 == "." } && value.contains(".")
}

private func ipv4Octets(_ value: String) -> [UInt8]? {
    let parts = value.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 4 else { return nil }
    var octets: [UInt8] = []
    for part in parts {
        guard !part.isEmpty, part.count <= 3,
              part.allSatisfy({ $0.isNumber }),
              let octet = UInt8(part)
        else { return nil }
        octets.append(octet)
    }
    return octets
}

private func isLocalIPv4Octets(_ octets: [UInt8]) -> Bool {
    switch octets[0] {
    case 10: true
    case 192: octets[1] == 168
    case 172: (16...31).contains(octets[1])
    case 169: octets[1] == 254
    default: false
    }
}

private func isValidSingleLabel(_ value: String) -> Bool {
    guard !value.isEmpty, value.count <= 63 else { return false }
    guard !value.hasPrefix("-"), !value.hasSuffix("-") else { return false }
    guard value.contains(where: { $0.isLetter }) else { return false }
    return value.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
}

private func isValidHostname(_ value: String) -> Bool {
    !value.split(separator: ".").contains { !isValidSingleLabel(String($0)) && $0 != "local" }
        && value.split(separator: ".").allSatisfy { !$0.isEmpty }
}

private func isLocalIPv6Groups(_ groups: [UInt16]) -> Bool {
    guard groups.count == 8 else { return false }
    if groups[0] == 0, groups[1] == 0, groups[2] == 0, groups[3] == 0, groups[4] == 0, groups[5] == 0xffff {
        return isLocalIPv4Octets([UInt8(groups[6] >> 8), UInt8(groups[6] & 0xff), UInt8(groups[7] >> 8), UInt8(groups[7] & 0xff)])
    }
    let first = groups[0]
    if first & 0xffc0 == 0xfe80 { return true }
    if first & 0xfe00 == 0xfc00 { return true }
    return false
}

private func ipv6Groups(_ value: String) -> [UInt16]? {
    var text = value
    if text.contains(".") {
        guard let colon = text.lastIndex(of: ":"),
              let octets = ipv4Octets(String(text[text.index(after: colon)...]))
        else { return nil }
        let high = UInt16(octets[0]) << 8 | UInt16(octets[1])
        let low = UInt16(octets[2]) << 8 | UInt16(octets[3])
        text = String(text[..<colon]) + ":" + String(high, radix: 16) + ":" + String(low, radix: 16)
    }
    guard !text.contains(":::") else { return nil }
    let halves = text.split(separator: ":", omittingEmptySubsequences: false)
    guard halves.count <= 8 else { return nil }
    let emptyHalf = halves.firstIndex { $0.isEmpty }
    if text.hasPrefix(":") && !text.hasPrefix("::") { return nil }
    if text.hasSuffix(":") && !text.hasSuffix("::") { return nil }

    func parseHalf(_ parts: ArraySlice<Substring>) -> [UInt16]? {
        var groups: [UInt16] = []
        for part in parts {
            guard !part.isEmpty, part.count <= 4,
                  let group = UInt16(part, radix: 16)
            else { return nil }
            groups.append(group)
        }
        return groups
    }

    guard let split = emptyHalf else {
        guard halves.count == 8 else { return nil }
        return parseHalf(halves[...])
    }
    guard halves[split...].prefix(2).count == 2, text.contains("::") else { return nil }
    let left = parseHalf(halves[..<split]) ?? []
    let rightStart = min(split + 2, halves.endIndex)
    guard let right = parseHalf(halves[rightStart...]) else { return nil }
    guard left.count + right.count <= 7 else { return nil }
    let filler = Array(repeating: UInt16(0), count: 8 - left.count - right.count)
    return left + filler + right
}
