import Foundation

/// Systematic Cauchy Reed-Solomon erasure code over GF(2^8) (primitive
/// polynomial x^8 + x^4 + x^3 + x^2 + 1, 0x11d), PR-H2's udp_fec.h. A block
/// has k <= 32 data shards and m <= 12 parity shards; parity row j is
///   P_j = sum_i C[j][i] * D_i,  C[j][i] = 1 / (X_i + Y_j),  X_i = i, Y_j = 32 + j
/// (addition is XOR). Any k of the k + m shards rebuild the data shards.
/// Data shards shorter than the block's shard length count as zero-padded.
public enum ScreenUDPFEC {
  public static let maxDataShards = 32
  public static let maxParityShards = 12

  private static let tables: (exp: [UInt8], log: [UInt8]) = {
    var exp = [UInt8](repeating: 0, count: 512), log = [UInt8](repeating: 0, count: 256)
    var x = 1
    for i in 0..<255 {
      exp[i] = UInt8(x)
      log[x] = UInt8(i)
      x <<= 1
      if x & 0x100 != 0 { x ^= 0x11D }
    }
    for i in 255..<512 { exp[i] = exp[i - 255] }
    return (exp, log)
  }()

  /// 256 x 256 products, row c = c * (0...255), so the inner loops are lookups.
  private static let mulTable: [UInt8] = {
    var t = [UInt8](repeating: 0, count: 256 * 256)
    for a in 1..<256 {
      for b in 1..<256 { t[a << 8 | b] = tables.exp[Int(tables.log[a]) + Int(tables.log[b])] }
    }
    return t
  }()

  public static func mul(_ a: UInt8, _ b: UInt8) -> UInt8 { mulTable[Int(a) << 8 | Int(b)] }

  public static func div(_ a: UInt8, _ b: UInt8) -> UInt8 {
    if a == 0 || b == 0 { return 0 }
    return tables.exp[Int(tables.log[Int(a)]) + 255 - Int(tables.log[Int(b)])]
  }

  public static func inv(_ a: UInt8) -> UInt8 { div(1, a) }

  public static func coefficient(parityRow j: Int, dataShard i: Int) -> UInt8 {
    inv(UInt8(i ^ (maxDataShards + j)))
  }

  /// dst ^= c * src over the first n bytes.
  private static func mulAdd(_ dst: inout [UInt8], _ src: [UInt8], _ c: UInt8, _ n: Int) {
    if c == 0 || n == 0 { return }
    dst.withUnsafeMutableBufferPointer { d in
      src.withUnsafeBufferPointer { s in
        if c == 1 {
          for i in 0..<n { d[i] ^= s[i] }
          return
        }
        mulTable.withUnsafeBufferPointer { t in
          let row = Int(c) << 8
          for i in 0..<n { d[i] ^= t[row | Int(s[i])] }
        }
      }
    }
  }

  private static func validShape(_ k: Int, _ m: Int) -> Bool {
    k >= 1 && k <= maxDataShards && m >= 0 && m <= maxParityShards
  }

  /// m parity shards of `length` bytes for k data shards (each <= length;
  /// shorter ones count as zero-padded). nil on k or m out of range.
  public static func encode(k: Int, m: Int, data: [[UInt8]], length: Int) -> [[UInt8]]? {
    guard validShape(k, m), data.count >= k else { return nil }
    var parity: [[UInt8]] = []
    for j in 0..<m {
      var p = [UInt8](repeating: 0, count: length)
      for i in 0..<k { mulAdd(&p, data[i], coefficient(parityRow: j, dataShard: i), min(data[i].count, length)) }
      parity.append(p)
    }
    return parity
  }

  /// shards[0..<k+m] are `length`-byte buffers, data first, then parity;
  /// present says which hold what was sent (data zero-padded to length).
  /// Rebuilds the missing data shards in place; false when fewer than k
  /// shards are present. Parity is not rebuilt.
  public static func decode(k: Int, m: Int, shards: inout [[UInt8]], present: [Bool], length: Int) -> Bool {
    guard validShape(k, m), shards.count >= k + m, present.count >= k + m else { return false }
    let missing = (0..<k).filter { !present[$0] }
    if missing.isEmpty { return true }
    var rows: [Int] = []
    for j in 0..<m where rows.count < missing.count && present[k + j] { rows.append(j) }
    guard rows.count == missing.count else { return false }
    let n = missing.count
    // A[r][c] = C[row r][missing c]; invert by Gauss-Jordan (a Cauchy
    // submatrix is always invertible).
    var a = [[UInt8]](repeating: [UInt8](repeating: 0, count: n), count: n)
    var invm = [[UInt8]](repeating: [UInt8](repeating: 0, count: n), count: n)
    for r in 0..<n {
      invm[r][r] = 1
      for c in 0..<n { a[r][c] = coefficient(parityRow: rows[r], dataShard: missing[c]) }
    }
    for col in 0..<n {
      var pivot = col
      while pivot < n && a[pivot][col] == 0 { pivot += 1 }
      if pivot == n { return false }
      if pivot != col { a.swapAt(pivot, col); invm.swapAt(pivot, col) }
      let scale = inv(a[col][col])
      for c in 0..<n { a[col][c] = mul(a[col][c], scale); invm[col][c] = mul(invm[col][c], scale) }
      for r in 0..<n where r != col && a[r][col] != 0 {
        let f = a[r][col]
        for c in 0..<n {
          a[r][c] ^= mul(f, a[col][c])
          invm[r][c] ^= mul(f, invm[col][c])
        }
      }
    }
    // b_r = P_{row r} minus the present data shards' share; each missing
    // shard d = sum_r inv[d][r] * b_r.
    var b: [[UInt8]] = []
    for r in 0..<n {
      var br = Array(shards[k + rows[r]].prefix(length))
      if br.count < length { br += [UInt8](repeating: 0, count: length - br.count) }
      for i in 0..<k where present[i] {
        mulAdd(&br, shards[i], coefficient(parityRow: rows[r], dataShard: i), min(length, shards[i].count))
      }
      b.append(br)
    }
    for (d, idx) in missing.enumerated() {
      var out = [UInt8](repeating: 0, count: length)
      for r in 0..<n { mulAdd(&out, b[r], invm[d][r], length) }
      shards[idx] = out
    }
    return true
  }
}
