// Span, as in the app's Timeline.swift (that file also holds SwiftUI views).
struct Span: Hashable {
  var start = 0.0
  var end: Double?
  static let whole = Span()
  static let shortest = 0.1
  func times(in length: Double) -> (start: Double, end: Double) {
    let s = min(max(0, start), max(0, length - Self.shortest))
    return (s, min(max(end ?? length, s + Self.shortest), length))
  }
  func shows(at t: Double, in length: Double) -> Bool {
    let r = times(in: length)
    return t >= r.start - 1e-6 && (t < r.end - 1e-6 || r.end >= length - 1e-6)
  }
}
