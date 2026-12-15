import Foundation

struct RawImageData: Hashable {
  var source: String
  var alt: String
  var destination: String?
}

extension InlineNode {
  var imageData: RawImageData? {
    switch self {
    case .image(let source, let children):
      return .init(source: source, alt: children.renderPlainText())
    case .link(let destination, let children) where children.count == 1:
      guard var imageData = children.first?.imageData else { return nil }
      imageData.destination = destination
      return imageData
    default:
      return nil
    }
  }
}

extension InlineNode {
  /// Text made from an AttributedString cannot contain an image. Keep images
  /// as sibling Text runs, retaining the enclosing formatting on nearby prose.
  /// For example, **P = $x$** becomes strong("P = "), image(x).
  func separatingInlineImages() -> [InlineNode] {
    switch self {
    case .strong, .emphasis, .strikethrough, .link:
      let runs = children.flatMap { $0.separatingInlineImages() }
      guard runs.contains(where: { if case .image = $0 { return true }; return false }) else {
        return [self]
      }
      var result: [InlineNode] = []
      var pending: [InlineNode] = []
      func flush() {
        guard !pending.isEmpty else { return }
        var wrapper = self
        wrapper.children = pending
        result.append(wrapper)
        pending.removeAll(keepingCapacity: true)
      }
      for run in runs {
        if case .image = run {
          flush()
          result.append(run)
        } else {
          pending.append(run)
        }
      }
      flush()
      return result
    default:
      return [self]
    }
  }
}
