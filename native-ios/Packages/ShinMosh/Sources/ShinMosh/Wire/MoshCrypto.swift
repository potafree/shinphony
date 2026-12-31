import CommonCrypto
import Foundation

public enum AES128Error: Error, Equatable, Sendable {
    case invalidKeyLength(Int)
    case invalidBlockLength(Int)
}

public struct AES128: Sendable {
    private let key: [UInt8]

    public init(key: [UInt8]) throws {
        guard key.count == kCCKeySizeAES128 else {
            throw AES128Error.invalidKeyLength(key.count)
        }
        self.key = key
    }

    public init(key: Data) throws {
        try self.init(key: [UInt8](key))
    }

    public func encryptBlock(_ block: [UInt8]) throws -> [UInt8] {
        try processBlock(block, operation: CCOperation(kCCEncrypt))
    }

    public func decryptBlock(_ block: [UInt8]) throws -> [UInt8] {
        try processBlock(block, operation: CCOperation(kCCDecrypt))
    }

    public func encryptBlock(_ block: Data) throws -> Data {
        Data(try encryptBlock([UInt8](block)))
    }

    public func decryptBlock(_ block: Data) throws -> Data {
        Data(try decryptBlock([UInt8](block)))
    }

    private func processBlock(_ block: [UInt8], operation: CCOperation) throws -> [UInt8] {
        guard block.count == kCCBlockSizeAES128 else {
            throw AES128Error.invalidBlockLength(block.count)
        }
        var output = [UInt8](repeating: 0, count: kCCBlockSizeAES128)
        var bytesMoved = 0
        let status = key.withUnsafeBytes { keyBuffer in
            block.withUnsafeBytes { blockBuffer in
                output.withUnsafeMutableBytes { outputBuffer in
                    CCCrypt(
                        operation,
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionECBMode),
                        keyBuffer.baseAddress,
                        kCCKeySizeAES128,
                        nil,
                        blockBuffer.baseAddress,
                        kCCBlockSizeAES128,
                        outputBuffer.baseAddress,
                        kCCBlockSizeAES128,
                        &bytesMoved
                    )
                }
            }
        }
        precondition(status == kCCSuccess && bytesMoved == kCCBlockSizeAES128)
        return output
    }
}

public enum OCBCipherError: Error, Equatable, Sendable {
    case invalidNonceLength(Int)
    case invalidTagLength(Int)
    case authenticationFailed
    case invalidPrintableKeyLength(Int)
    case invalidPrintableKeyEncoding
}

public struct OCBSealedBox: Equatable, Sendable {
    public let ciphertext: Data
    public let tag: Data

    public init(ciphertext: Data, tag: Data) {
        self.ciphertext = ciphertext
        self.tag = tag
    }
}

public enum OCBNonce {
    public static let recommendedLength = 12

    public static func random(length: Int = recommendedLength) throws -> Data {
        guard (1...15).contains(length) else {
            throw OCBCipherError.invalidNonceLength(length)
        }
        var generator = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: length)
        for index in 0..<length {
            bytes[index] = UInt8.random(in: 0...UInt8.max, using: &generator)
        }
        return Data(bytes)
    }

    public static func from(messageId: UInt32, sequence: UInt64) -> Data {
        var bytes = Data(capacity: recommendedLength)
        withUnsafeBytes(of: messageId.bigEndian) { bytes.append(contentsOf: $0) }
        withUnsafeBytes(of: sequence.bigEndian) { bytes.append(contentsOf: $0) }
        return bytes
    }

    public static func validate(_ nonce: Data) throws {
        guard (1...15).contains(nonce.count) else {
            throw OCBCipherError.invalidNonceLength(nonce.count)
        }
    }
}

public struct MoshBase64Key: Equatable, Sendable {
    public let raw: Data

    public init(raw: Data) throws {
        guard raw.count == 16 else {
            throw OCBCipherError.invalidPrintableKeyLength(raw.count)
        }
        self.raw = Data(raw)
    }

    public init(printable: String) throws {
        guard printable.count == 22 else {
            throw OCBCipherError.invalidPrintableKeyLength(printable.count)
        }
        guard printable.utf8.count == 22,
              let decoded = Data(base64Encoded: printable + "=="),
              decoded.count == 16
        else {
            throw OCBCipherError.invalidPrintableKeyEncoding
        }
        self.raw = decoded
    }

    public var printable: String {
        String(raw.base64EncodedString().prefix(22))
    }
}

public struct OCBCipher: Sendable {
    private let aes: AES128
    public let tagLength: Int

    public init(key: Data, tagLength: Int = 16) throws {
        self.aes = try AES128(key: key)
        guard (1...16).contains(tagLength) else {
            throw OCBCipherError.invalidTagLength(tagLength)
        }
        self.tagLength = tagLength
    }

    public func seal(plaintext: Data, nonce: Data, associatedData: Data = Data()) throws -> OCBSealedBox {
        try OCBNonce.validate(nonce)
        let lStar = try aes.encryptBlock(OCBBlockOps.zero)
        let lDollar = OCBBlockOps.doubleBlock(lStar)
        var lValues = [OCBBlockOps.doubleBlock(lDollar)]
        var offset = try initialOffset(nonce: [UInt8](nonce))
        let adHash = try hashAssociatedData([UInt8](associatedData), lStar: lStar, lValues: &lValues)

        let plainBytes = [UInt8](plaintext)
        var checksum = OCBBlockOps.zero
        var ciphertext: [UInt8] = []
        ciphertext.reserveCapacity(plainBytes.count)
        let fullBlocks = plainBytes.count / 16

        for blockNumber in 1..<(fullBlocks + 1) {
            let start = (blockNumber - 1) * 16
            let plainBlock = Array(plainBytes[start..<(start + 16)])
            offset = OCBBlockOps.xor(offset, lValue(ntz: blockNumber.trailingZeroBitCount, lValues: &lValues))
            let encrypted = try aes.encryptBlock(OCBBlockOps.xor(plainBlock, offset))
            let cipherBlock = OCBBlockOps.xor(encrypted, offset)
            ciphertext.append(contentsOf: cipherBlock)
            checksum = OCBBlockOps.xor(checksum, plainBlock)
        }

        let remainder = plainBytes.count % 16
        if remainder > 0 {
            offset = OCBBlockOps.xor(offset, lStar)
            let pad = try aes.encryptBlock(offset)
            let start = fullBlocks * 16
            let partialPlaintext = Array(plainBytes[start..<(start + remainder)])
            ciphertext.append(contentsOf: OCBBlockOps.xorPrefix(partialPlaintext, pad))
            checksum = OCBBlockOps.xor(checksum, OCBBlockOps.pad(partialPlaintext))
        }

        let tagInput = OCBBlockOps.xor(OCBBlockOps.xor(checksum, offset), lDollar)
        let encryptedTagInput = try aes.encryptBlock(tagInput)
        let fullTag = OCBBlockOps.xor(encryptedTagInput, adHash)
        return OCBSealedBox(
            ciphertext: Data(ciphertext),
            tag: Data(fullTag.prefix(tagLength))
        )
    }

    public func open(ciphertext: Data, nonce: Data, tag: Data, associatedData: Data = Data()) throws -> Data {
        try OCBNonce.validate(nonce)
        guard tag.count == tagLength else {
            throw OCBCipherError.invalidTagLength(tag.count)
        }
        let lStar = try aes.encryptBlock(OCBBlockOps.zero)
        let lDollar = OCBBlockOps.doubleBlock(lStar)
        var lValues = [OCBBlockOps.doubleBlock(lDollar)]
        var offset = try initialOffset(nonce: [UInt8](nonce))
        let adHash = try hashAssociatedData([UInt8](associatedData), lStar: lStar, lValues: &lValues)

        let cipherBytes = [UInt8](ciphertext)
        var checksum = OCBBlockOps.zero
        var plaintext: [UInt8] = []
        plaintext.reserveCapacity(cipherBytes.count)
        let fullBlocks = cipherBytes.count / 16

        for blockNumber in 1..<(fullBlocks + 1) {
            let start = (blockNumber - 1) * 16
            let cipherBlock = Array(cipherBytes[start..<(start + 16)])
            offset = OCBBlockOps.xor(offset, lValue(ntz: blockNumber.trailingZeroBitCount, lValues: &lValues))
            let decrypted = try aes.decryptBlock(OCBBlockOps.xor(cipherBlock, offset))
            let plainBlock = OCBBlockOps.xor(decrypted, offset)
            plaintext.append(contentsOf: plainBlock)
            checksum = OCBBlockOps.xor(checksum, plainBlock)
        }

        let remainder = cipherBytes.count % 16
        if remainder > 0 {
            offset = OCBBlockOps.xor(offset, lStar)
            let pad = try aes.encryptBlock(offset)
            let start = fullBlocks * 16
            let partialCiphertext = Array(cipherBytes[start..<(start + remainder)])
            let partialPlaintext = OCBBlockOps.xorPrefix(partialCiphertext, pad)
            plaintext.append(contentsOf: partialPlaintext)
            checksum = OCBBlockOps.xor(checksum, OCBBlockOps.pad(partialPlaintext))
        }

        let tagInput = OCBBlockOps.xor(OCBBlockOps.xor(checksum, offset), lDollar)
        let encryptedTagInput = try aes.encryptBlock(tagInput)
        let fullTag = OCBBlockOps.xor(encryptedTagInput, adHash)
        let expectedTag = Data(fullTag.prefix(tag.count))
        guard OCBBlockOps.constantTimeEqual(tag, expectedTag) else {
            throw OCBCipherError.authenticationFailed
        }

        return Data(plaintext)
    }

    private func initialOffset(nonce: [UInt8]) throws -> [UInt8] {
        var nonceBlock = OCBBlockOps.zero
        nonceBlock[0] = UInt8(((tagLength * 8) % 128) << 1)
        let start = 16 - nonce.count
        nonceBlock[start - 1] |= 0x01
        for index in 0..<nonce.count {
            nonceBlock[start + index] = nonce[index]
        }

        let bottom = Int(nonceBlock[15] & 0x3F)
        nonceBlock[15] &= 0xC0
        let kTop = try aes.encryptBlock(nonceBlock)
        var stretch = kTop
        stretch.reserveCapacity(24)
        for index in 0..<8 {
            stretch.append(kTop[index] ^ kTop[index + 1])
        }

        let byteShift = bottom / 8
        let bitShift = bottom % 8
        var offset = OCBBlockOps.zero
        for index in 0..<16 {
            let first = stretch[byteShift + index]
            if bitShift == 0 {
                offset[index] = first
            } else {
                let second = stretch[byteShift + index + 1]
                offset[index] = (first << bitShift) | (second >> (8 - bitShift))
            }
        }
        return offset
    }

    private func hashAssociatedData(
        _ associatedData: [UInt8],
        lStar: [UInt8],
        lValues: inout [[UInt8]]
    ) throws -> [UInt8] {
        var sum = OCBBlockOps.zero
        var offset = OCBBlockOps.zero
        let fullBlocks = associatedData.count / 16

        for blockNumber in 1..<(fullBlocks + 1) {
            let start = (blockNumber - 1) * 16
            let block = Array(associatedData[start..<(start + 16)])
            offset = OCBBlockOps.xor(offset, lValue(ntz: blockNumber.trailingZeroBitCount, lValues: &lValues))
            let encrypted = try aes.encryptBlock(OCBBlockOps.xor(block, offset))
            sum = OCBBlockOps.xor(sum, encrypted)
        }

        let remainder = associatedData.count % 16
        if remainder > 0 {
            let start = fullBlocks * 16
            let partialBlock = Array(associatedData[start..<(start + remainder)])
            offset = OCBBlockOps.xor(offset, lStar)
            let encrypted = try aes.encryptBlock(OCBBlockOps.xor(OCBBlockOps.pad(partialBlock), offset))
            sum = OCBBlockOps.xor(sum, encrypted)
        }

        return sum
    }

    private func lValue(ntz: Int, lValues: inout [[UInt8]]) -> [UInt8] {
        while lValues.count <= ntz {
            lValues.append(OCBBlockOps.doubleBlock(lValues[lValues.count - 1]))
        }
        return lValues[ntz]
    }
}

public enum OCBTestHooks {
    public static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        OCBBlockOps.constantTimeEqual(lhs, rhs)
    }
}

private enum OCBBlockOps {
    static var zero: [UInt8] { [UInt8](repeating: 0, count: 16) }

    static func xor(_ lhs: [UInt8], _ rhs: [UInt8]) -> [UInt8] {
        var output = zero
        for index in 0..<16 {
            output[index] = lhs[index] ^ rhs[index]
        }
        return output
    }

    static func xorPrefix(_ lhs: [UInt8], _ rhs: [UInt8]) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: lhs.count)
        for index in 0..<lhs.count {
            output[index] = lhs[index] ^ rhs[index]
        }
        return output
    }

    static func doubleBlock(_ block: [UInt8]) -> [UInt8] {
        var output = zero
        var carry: UInt8 = 0
        for index in stride(from: 15, through: 0, by: -1) {
            let value = block[index]
            output[index] = (value << 1) | carry
            carry = (value & 0x80) >> 7
        }
        if carry != 0 {
            output[15] ^= 0x87
        }
        return output
    }

    static func pad(_ bytes: [UInt8]) -> [UInt8] {
        var output = zero
        for index in 0..<bytes.count {
            output[index] = bytes[index]
        }
        if bytes.count < 16 {
            output[bytes.count] = 0x80
        }
        return output
    }

    static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for (a, b) in zip(lhs, rhs) {
            diff |= a ^ b
        }
        return diff == 0
    }
}

public enum MoshHexError: Error, Equatable, Sendable {
    case oddLength(Int)
    case invalidHexByte(String)
}

public func moshHexToData(_ hex: String) throws -> Data {
    let cleaned = hex.replacingOccurrences(of: " ", with: "")
    guard cleaned.count % 2 == 0 else {
        throw MoshHexError.oddLength(cleaned.count)
    }
    var bytes: [UInt8] = []
    bytes.reserveCapacity(cleaned.count / 2)
    var index = cleaned.startIndex
    while index < cleaned.endIndex {
        let next = cleaned.index(index, offsetBy: 2)
        let pair = String(cleaned[index..<next])
        guard let value = UInt8(pair, radix: 16) else {
            throw MoshHexError.invalidHexByte(pair)
        }
        bytes.append(value)
        index = next
    }
    return Data(bytes)
}

