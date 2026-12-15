import SwiftUI

/// Marks a run that should sit on a rounded capsule (Keystone addition).
@available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, *)
struct PillAttribute: TextAttribute {
  /// 0 = inline code, 1 = source / citation pill
  var kind: Int
}

/// Draws continuous rounded capsules behind pill runs, then the text on top.
/// Links inside pills stay tappable because the text itself is unchanged.
@available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, *)
public struct PillTextRenderer: TextRenderer {
  public init() {}

  public func draw(layout: Text.Layout, in context: inout GraphicsContext) {
    for line in layout {
      var current: (rect: CGRect, kind: Int)?
      func flush(_ ctx: inout GraphicsContext) {
        guard let c = current else { return }
        let r = c.rect.insetBy(dx: c.kind == 1 ? -3 : -2.5, dy: c.kind == 1 ? -1.5 : -1)
        let path = Path(roundedRect: r, cornerRadius: c.kind == 1 ? r.height / 2 : 6, style: .continuous)
        ctx.fill(path, with: c.kind == 1 ? .style(.fill.secondary) : .style(.fill.tertiary))
        current = nil
      }
      for run in line {
        if let p = run[PillAttribute.self] {
          let rect = run.typographicBounds.rect
          if let c = current, c.kind == p.kind, abs(c.rect.maxX - rect.minX) < 1.5 {
            current = (c.rect.union(rect), p.kind)
          } else {
            flush(&context)
            current = (rect, p.kind)
          }
        } else {
          flush(&context)
        }
      }
      flush(&context)
    }
    for line in layout { context.draw(line) }
  }
}
