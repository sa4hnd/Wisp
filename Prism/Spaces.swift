import SwiftUI
import PDFKit
import PhotosUI
import UniformTypeIdentifiers

/// A file kept in a space. The bytes live on disk; this is the index entry.
struct SpaceFile: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var kind: String          // "pdf" | "image" | "text"
    var mediaType: String
    var size: Int
    var pages: Int?
    var addedAt = Date()

    var symbol: String { kind == "pdf" ? "doc.richtext" : kind == "image" ? "photo" : "doc.plaintext" }
    var detail: String {
        let s = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        if let p = pages { return "\(p) page\(p == 1 ? "" : "s") · \(s)" }
        return s
    }
}

/// Disk storage for space files plus a small cache of their API blocks.
enum SpaceStorage {
    static let blocks = NSCache<NSString, JSONValueBox>()

    static func dir(_ space: UUID) -> URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Spaces/\(space.uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static func url(_ space: UUID, _ f: SpaceFile) -> URL { dir(space).appendingPathComponent(f.id.uuidString) }

    /// Writes an attachment into the space and returns its index entry.
    static func store(_ a: Attachment, in space: UUID) throws -> SpaceFile {
        let kind = a.kind == .pdf ? "pdf" : a.kind == .image ? "image" : "text"
        let pages = a.kind == .pdf ? PDFDocument(data: a.data)?.pageCount : nil
        let f = SpaceFile(name: a.name, kind: kind, mediaType: a.mediaType, size: a.data.count, pages: pages)
        try a.data.write(to: url(space, f), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return f
    }

    static func remove(_ f: SpaceFile, in space: UUID) {
        try? FileManager.default.removeItem(at: url(space, f))
        blocks.removeObject(forKey: f.id.uuidString as NSString)
    }

    static func removeAll(_ space: UUID) { try? FileManager.default.removeItem(at: dir(space)) }

    static func data(_ f: SpaceFile, in space: UUID) -> Data? { try? Data(contentsOf: url(space, f)) }

    /// The Messages API content block for a file (same shape as a chat attachment), cached in memory.
    static func block(_ f: SpaceFile, in space: UUID) -> JSONValue? {
        let key = f.id.uuidString as NSString
        if let b = blocks.object(forKey: key) { return b.value }
        guard let d = data(f, in: space) else { return nil }
        let kind: Attachment.Kind = f.kind == "pdf" ? .pdf : f.kind == "image" ? .image : .text
        let b = Attachment(kind: kind, name: f.name, mediaType: f.mediaType, data: d).block
        blocks.setObject(JSONValueBox(b), forKey: key)
        return b
    }
}

final class JSONValueBox { let value: JSONValue; init(_ v: JSONValue) { value = v } }

// MARK: - Store

extension ChatStore {
    /// Space files for the conversation's space, in a fixed order so the cached prefix stays identical.
    func spaceDocuments(_ c: Conversation?) -> [JSONValue] {
        guard let s = subject(c?.subjectID) else { return [] }
        return s.files.compactMap { SpaceStorage.block($0, in: s.id) }
    }

    func addFiles(_ atts: [Attachment], to space: UUID) async -> Bool {
        let added = await Task.detached(priority: .userInitiated) { atts.compactMap { try? SpaceStorage.store($0, in: space) } }.value
        guard let i = subjects.firstIndex(where: { $0.id == space }) else {
            for file in added { SpaceStorage.remove(file, in: space) }
            return false
        }
        withAnimation(.snappy) { subjects[i].files += added }
        return added.count == atts.count
    }

    func removeFile(_ f: SpaceFile, from space: UUID) {
        guard let i = subjects.firstIndex(where: { $0.id == space }) else { return }
        withAnimation(.snappy) { subjects[i].files.removeAll { $0.id == f.id } }
        SpaceStorage.remove(f, in: space)
    }

    func deleteSpace(_ id: UUID) {
        for i in conversations.indices where conversations[i].subjectID == id {
            conversations[i].subjectID = nil
            Persistence.save(conversations[i])
        }
        if draftSubjectID == id { draftSubjectID = nil }
        withAnimation(.snappy) { subjects.removeAll { $0.id == id } }
        SpaceStorage.removeAll(id)
    }

    func chats(in space: UUID) -> [Conversation] {
        conversations.filter { !$0.isTemporary && $0.subjectID == space && !$0.messages.isEmpty }.sorted { $0.updatedAt > $1.updatedAt }
    }
}

// MARK: - Sidebar section

struct SpaceIcon: View {
    let space: Subject
    var size: CGFloat = 30
    var body: some View {
        Image(systemName: space.icon)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(space.tint)
            .frame(width: size, height: size)
            .background(space.tint.opacity(0.16), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
    }
}

// MARK: - Space page

struct SpaceView: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let spaceID: UUID
    var close: () -> Void

    @State private var showFiles = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var importing = 0
    @State private var importError = false
    @State private var editing: Subject?
    @State private var confirmDelete = false
    @State private var preview: CiteTarget?

    var space: Subject? { store.subjects.first { $0.id == spaceID } }

    var body: some View {
        NavigationStack {
            if let s = space {
                List {
                    header(s)
                    filesSection(s)
                    instructionsSection(s)
                    chatsSection(s)
                }
                .listSectionSpacing(18)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button { editing = s } label: { Label("Edit Space", systemImage: "pencil") }
                            Button(role: .destructive) { confirmDelete = true } label: { Label("Delete Space", systemImage: "trash") }
                        } label: { Image(systemName: "ellipsis") }
                    }
                }
                .fileImporter(isPresented: $showFiles, allowedContentTypes: [.pdf, .image, .plainText, .text, .commaSeparatedText, .json], allowsMultipleSelection: true) { result in
                    guard case .success(let urls) = result else { return }
                    Task {
                        let atts = await AttachmentFactory.files(urls)
                        importError = atts.count != urls.count
                        add(atts)
                    }
                }
                .alert("Some files couldn’t be added", isPresented: $importError) {
                    Button("OK") {}
                } message: {
                    Text("Check storage and choose readable, unlocked PDFs, images or text files.")
                }
                .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 10, matching: .images)
                .onChange(of: photoItems) { _, items in
                    guard !items.isEmpty else { return }
                    photoItems = []
                    Task {
                        var atts: [Attachment] = []
                        for it in items {
                            if let d = try? await it.loadTransferable(type: Data.self), let a = AttachmentFactory.image(data: d) { atts.append(a) }
                        }
                        add(atts)
                    }
                }
                .sheet(item: $editing) { SubjectForm(subject: $0) }
                .sheet(item: $preview) { DocumentViewer(target: $0) }
                .confirmationDialog("Delete \(s.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete Space", role: .destructive) {
                        Haptics.shared.warning()
                        dismiss()
                        store.deleteSpace(s.id)
                    }
                } message: { Text("Its files are removed. Chats stay in your history.") }
            }
        }
        .presentationDetents([.large])
        .presentationCornerRadius(28)
    }

    private func header(_ s: Subject) -> some View {
        Section {
            VStack(spacing: 12) {
                SpaceIcon(space: s, size: 64)
                Text(s.name).font(.system(size: 24, weight: .bold)).tracking(-0.3).multilineTextAlignment(.center)
                let n = store.chats(in: s.id).count
                Text("\(n) chat\(n == 1 ? "" : "s") · \(s.files.count) file\(s.files.count == 1 ? "" : "s")")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                Button {
                    Haptics.shared.press()
                    dismiss()
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { _ = store.newChat(subject: s.id) }
                    close()
                } label: {
                    Label("New chat in \(s.name)", systemImage: "square.and.pencil")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity).frame(height: 50)
                }
                .buttonStyle(.glassProminent)
                .tint(.primary)
                .foregroundStyle(Color(.systemBackground))
                .padding(.top, 6)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .listRowBackground(Color.clear)
        }
    }

    private func filesSection(_ s: Subject) -> some View {
        Section {
            ForEach(s.files) { f in
                Button {
                    Haptics.shared.tap()
                    if let b = SpaceStorage.block(f, in: s.id), f.kind != "image" { preview = CiteTarget(document: b, page: nil, quote: nil) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: f.symbol).font(.system(size: 17)).foregroundStyle(s.tint)
                            .frame(width: 36, height: 36)
                            .background(s.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.name).foregroundStyle(.primary).lineLimit(1)
                            Text(f.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .swipeActions {
                    Button(role: .destructive) { Haptics.shared.tap(); store.removeFile(f, from: s.id) } label: { Label("Remove", systemImage: "trash") }
                }
                .contextMenu {
                    Button(role: .destructive) { store.removeFile(f, from: s.id) } label: { Label("Remove", systemImage: "trash") }
                }
            }
            if importing > 0 {
                HStack(spacing: 12) {
                    SkeletonLine(width: 36, height: 36, radius: 9)
                    VStack(alignment: .leading, spacing: 6) { SkeletonLine(width: 160, height: 12); SkeletonLine(width: 90, height: 10) }
                }
                .transition(.opacity)
            }
            Menu {
                Button { showFiles = true } label: { Label("Files", systemImage: "folder") }
                Button { showPhotos = true } label: { Label("Photos", systemImage: "photo.on.rectangle") }
            } label: {
                Label("Add Files", systemImage: "plus.circle.fill").font(.body.weight(.medium))
            }
        } header: {
            Text("Space Files")
        } footer: {
            Text(filesFooter(s))
        }
    }

    private func filesFooter(_ s: Subject) -> String {
        let pages = s.files.compactMap(\.pages).reduce(0, +)
        var t = "Every chat in this space can read and cite these files, so you don't need to attach them again."
        if pages > 0 { t += " \(pages) pages in total." }
        if pages > 400 { t += " That's a lot: replies will be slower and cost more, so keep only what you need now." }
        return t
    }

    private func instructionsSection(_ s: Subject) -> some View {
        Section("Instructions") {
            Button { editing = s } label: {
                HStack {
                    Text(s.instructions.isEmpty ? "Add topics, references or formatting preferences…" : s.instructions)
                        .foregroundStyle(s.instructions.isEmpty ? .secondary : .primary)
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func chatsSection(_ s: Subject) -> some View {
        let chats = store.chats(in: s.id)
        return Section("Chats") {
            if chats.isEmpty {
                Text("Chats you start here appear in this space.").foregroundStyle(.secondary)
            }
            ForEach(chats) { c in
                Button {
                    Haptics.shared.tap()
                    store.select(c.id)
                    dismiss()
                    close()
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(c.title).foregroundStyle(.primary).lineLimit(1)
                        Text(c.updatedAt, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func add(_ atts: [Attachment]) {
        guard !atts.isEmpty else { return }
        withAnimation(.snappy) { importing += 1 }
        Task {
            let saved = await store.addFiles(atts, to: spaceID)
            withAnimation(.snappy) { importing -= 1 }
            if saved { Haptics.shared.success() } else { importError = true }
        }
    }
}
