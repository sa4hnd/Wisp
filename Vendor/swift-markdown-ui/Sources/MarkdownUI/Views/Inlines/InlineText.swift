import SwiftUI

struct InlineText: View {
  @Environment(\.inlineImageProvider) private var inlineImageProvider
  @Environment(\.baseURL) private var baseURL
  @Environment(\.imageBaseURL) private var imageBaseURL
  @Environment(\.softBreakMode) private var softBreakMode
  @Environment(\.theme) private var theme

  @State private var inlineImages: [String: Image] = [:]

  private let inlines: [InlineNode]

  init(_ inlines: [InlineNode]) {
    self.inlines = inlines.flatMap { $0.separatingInlineImages() }
  }

  var body: some View {
    TextStyleAttributesReader { attributes in
      self.inlines.renderText(
        baseURL: self.baseURL,
        textStyles: .init(
          code: self.theme.code,
          emphasis: self.theme.emphasis,
          strong: self.theme.strong,
          strikethrough: self.theme.strikethrough,
          link: self.theme.link
        ),
        images: self.resolvedImages,
        softBreakMode: self.softBreakMode,
        attributes: attributes
      )
    }
    .modifier(PillRendering())
    .task(id: self.inlines) {
      self.inlineImages = (try? await self.loadInlineImages()) ?? [:]
    }
  }

  /// Images the app can produce synchronously (rendered math, pills) are resolved during render,
  /// so streaming paragraphs never flash without them. Others still load asynchronously.
  private var resolvedImages: [String: Image] {
    guard let sync = InlineImageSync.resolve else { return self.inlineImages }
    var out = self.inlineImages
    for image in self.inlines.compactMap(\.imageData) where out[image.source] == nil {
      if let url = URL(string: image.source, relativeTo: self.imageBaseURL), let img = sync(url) {
        out[image.source] = img
      }
    }
    return out
  }

  private func loadInlineImages() async throws -> [String: Image] {
    let images = Set(self.inlines.compactMap(\.imageData))
    guard !images.isEmpty else { return [:] }

    return try await withThrowingTaskGroup(of: (String, Image).self) { taskGroup in
      for image in images {
        guard let url = URL(string: image.source, relativeTo: self.imageBaseURL) else {
          continue
        }

        taskGroup.addTask {
          (image.source, try await self.inlineImageProvider.image(with: url, label: image.alt))
        }
      }

      var inlineImages: [String: Image] = [:]

      for try await result in taskGroup {
        inlineImages[result.0] = result.1
      }

      return inlineImages
    }
  }
}


/// Hook for synchronous inline images (Keystone addition).
public enum InlineImageSync {
  @MainActor public static var resolve: ((URL) -> Image?)?
}

private struct PillRendering: ViewModifier {
  func body(content: Content) -> some View {
    if #available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, *) {
      content.textRenderer(PillTextRenderer())
    } else {
      content
    }
  }
}
