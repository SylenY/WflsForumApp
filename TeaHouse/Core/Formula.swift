import Foundation

// Split before Markdown consumes TeX escapes. Keep code and pending streamed math intact.
enum FormulaPart: Equatable {
  case prose(String)
  case literal(String)
  case math(String, raw: String, display: Bool)

  static func split(_ text: String) -> [Self] {
    let chars = Array(text)
    let count = chars.count
    var parts = [Self]()
    var start = 0
    var i = 0
    func matches(_ marker: String, at index: Int) -> Bool {
      index < count && chars[index...].starts(with: marker)
    }
    func flush(_ end: Int) {
      if end > start { parts.append(.prose(String(chars[start..<end]))) }
    }
    while i < count {
      if chars[i] == "`" || matches("~~~", at: i) {
        let mark = chars[i]
        var end = i + 1
        while end < count && chars[end] == mark { end += 1 }
        let fence = String(chars[i..<end])
        i = end
        while i < count && !matches(fence, at: i) { i += 1 }
        i += fence.count
        continue
      }
      let close: String
      let display: Bool
      if matches("$$", at: i) {
        close = "$$"
        display = true
      } else if matches(#"\["#, at: i) {
        close = #"\]"#
        display = true
      } else if matches(#"\("#, at: i) {
        close = #"\)"#
        display = false
      } else if chars[i] == "$", i + 1 < count, !chars[i + 1].isWhitespace {
        close = "$"
        display = false
      } else {
        i += chars[i] == "\\" ? 2 : 1
        continue
      }
      let body = i + close.count
      var end = body
      var depth = 0
      while end < count {
        if chars[end] == "`" || (close == "$" && chars[end].isNewline) { break }
        if depth == 0 && matches(close, at: end) { break }
        if chars[end] == "\\" {
          end += 2
          continue
        }
        if chars[end] == "{" { depth += 1 }
        if chars[end] == "}" { depth = max(0, depth - 1) }
        end += 1
      }
      if !matches(close, at: end) {
        flush(i)
        start = min(end, count)
        parts.append(.literal(String(chars[i..<start])))
        i = start
        continue
      }
      if close == "$" && (chars[end - 1].isWhitespace || matches("$$", at: end)) {
        i = end
        continue
      }
      flush(i)
      let tex = String(chars[body..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
      start = end + close.count
      let raw = String(chars[i..<start])
      parts.append(tex.isEmpty ? .literal(raw) : .math(tex, raw: raw, display: display))
      i = start
    }
    flush(count)
    return parts
  }
}
