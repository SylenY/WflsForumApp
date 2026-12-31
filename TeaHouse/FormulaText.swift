import SwiftMath
import SwiftUI

@MainActor private final class FormulaImage {
  static let cache: NSCache<NSString, FormulaImage> = {
    let result = NSCache<NSString, FormulaImage>()
    result.countLimit = 128
    result.totalCostLimit = 12 * 1024 * 1024
    return result
  }()
  let image: Image
  let descent: CGFloat
  let width: CGFloat
  init(_ value: MTImage, descent: CGFloat) {
    #if os(iOS)
      image = Image(uiImage: value).renderingMode(.template)
    #else
      image = Image(nsImage: value).renderingMode(.template)
    #endif
    width = value.size.width
    self.descent = descent
  }
  static func render(_ tex: String, display: Bool, size: CGFloat) -> FormulaImage? {
    // Bound the raster work for model-generated input, including nested fractions.
    guard tex.utf8.count <= 1200, tex.filter({ $0 == "{" }).count <= 80,
      tex.filter({ $0 == "\\" }).count <= 100
    else { return nil }
    let key = "\(display)-\(size)-\(tex)" as NSString
    if let hit = cache.object(forKey: key) { return hit }
    var math = MathImage(
      latex: tex, fontSize: size, textColor: .black,
      labelMode: display ? .display : .text)
    math.contentInsets = .init(top: 2, left: 2, bottom: 2, right: 2)
    let (error, value, metrics) = math.asImage()
    guard error == nil, let value, let metrics else { return nil }
    let result = FormulaImage(value, descent: metrics.descent + 2)
    cache.setObject(result, forKey: key, cost: Int(value.size.width * value.size.height * 36))
    return result
  }
}

struct FormulaText: View {
  let source: String
  let markdown: Bool
  @ScaledMetric(relativeTo: .body) private var size: CGFloat = 17
  private enum Line {
    case paragraph(Text)
    case equation(Image, String)
  }
  private var lines: [Line] {
    var output = [Line]()
    var paragraph: Text?
    func append(_ value: Text) { paragraph = paragraph.map { $0 + value } ?? value }
    func flush() {
      if let paragraph { output.append(.paragraph(paragraph)) }
      paragraph = nil
    }
    let parts = FormulaPart.split(source)
    func displayMath(_ index: Int) -> Bool {
      guard parts.indices.contains(index), case .math(_, _, true) = parts[index] else {
        return false
      }
      return true
    }
    for (index, part) in parts.enumerated() {
      switch part {
      case .prose(var text):
        // The stack already inserts a line break on each side of a display equation.
        if displayMath(index - 1), text.first?.isNewline == true { text.removeFirst() }
        if displayMath(index + 1), text.last?.isNewline == true { text.removeLast() }
        if text.isEmpty { continue }
        if markdown,
          let rich = try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        {
          append(Text(rich))
        } else {
          append(Text(verbatim: text))
        }
      case .literal(let raw): append(Text(verbatim: raw))
      case .math(let tex, let raw, let display):
        guard let result = FormulaImage.render(tex, display: display, size: min(size, 32)) else {
          append(Text(verbatim: raw))
          continue
        }
        if display || result.width > 220 {
          flush()
          output.append(.equation(result.image, tex))
        } else {
          append(Text(result.image).baselineOffset(-result.descent).accessibilityLabel(Text(tex)))
        }
      }
    }
    flush()
    return output
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
        switch line {
        case .paragraph(let content):
          content.lineSpacing(5).fixedSize(horizontal: false, vertical: true)
        case .equation(let image, let tex):
          ViewThatFits(in: .horizontal) {
            image.fixedSize()
            ScrollView(.horizontal) { image.fixedSize().padding(.bottom, 4) }
          }.frame(maxWidth: .infinity).accessibilityLabel(tex)
        }
      }
    }.contextMenu {
      Button("复制原文", systemImage: "doc.on.doc") {
        #if os(iOS)
          UIPasteboard.general.string = source
        #else
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(source, forType: .string)
        #endif
      }
    }
  }
}
