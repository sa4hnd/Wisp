import SwiftUI
import PhotosUI
import PDFKit
import UniformTypeIdentifiers

struct ChatView: View {
    @Environment(ChatStore.self) private var store
    let draft: Draft
    @Binding var showEffort: Bool
    let openSidebar: () -> Void
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var busy: String?
    @State private var notice: String?
    @State private var exportURL: URL?
    @State private var showUsage = false
    @FocusState private var focused: Bool
    @State private var probe = KeyboardProbe()

    var conversation: Conversation? { store.selected }
    var streaming: Bool { store.isStreaming(store.selectedID) }

    var body: some View {
        let current = store.selected
        ZStack {
            WispTheme.paper.ignoresSafeArea()
            if let c = current, !c.messages.isEmpty {
                MessagesList(conversation: c, version: MessagesList.version(c),
                             liveReply: c.messages.last.flatMap { $0.isStreaming ? store.live[$0.id] : nil })
                    .equatable()
                    .id(c.id)
                    .transition(.opacity)
            } else if current == nil && !store.isLoaded {
                ChatSkeleton().transition(.identity)
            } else {
                StudyHome()
                    .contentShape(Rectangle())
                    .onTapGesture { focused = false }
                    .overlay(alignment: .bottom) {
                        if conversation?.isTemporary == true {
                            TemporaryOptions().padding(.horizontal, 24).padding(.bottom, 18)
                        }
                    }
                    .transition(.opacity)
            }
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                Composer(draft: draft, focused: $focused, streaming: streaming,
                         showEffort: $showEffort, onSend: { send() }, onStop: { if let id = store.selectedID { store.stop(id) } })
            }
        }
        .background(WispTheme.paper.ignoresSafeArea())
        .onChange(of: showEffort) { _, shown in
            if shown { focused = false; Task { await store.refreshUsage() } }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Chats", systemImage: "line.3.horizontal", action: openSidebar)
            }
            ToolbarItem(placement: .principal) {
                HeaderTitle(showUsage: $showUsage, showEffort: $showEffort) {
                    if let c = conversation, !c.messages.isEmpty {
                        Section("Chat") {
                            if !c.isTemporary {
                                Button { newTitle = c.title; renaming = true } label: { Label("Rename", systemImage: "pencil") }
                                Button { store.togglePin(c.id) } label: { Label(c.pinned ? "Unpin" : "Pin", systemImage: c.pinned ? "pin.slash" : "pin") }
                            }
                            ShareLink(item: transcript(c)) { Label("Share Chat", systemImage: "square.and.arrow.up") }
                            Divider()
                            Button { exportPDF(c) } label: { Label("Export as PDF", systemImage: "doc.richtext") }
                            Divider()
                            Button(role: .destructive) { withAnimation { store.delete(c.id) } } label: { Label(c.isTemporary ? "End temporary chat" : "Delete", systemImage: "trash") }
                        }
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if conversation?.messages.isEmpty ?? true {
                    let temporary = conversation?.isTemporary == true
                    Button {
                        Haptics.shared.select()
                        withAnimation(.snappy) { store.setChatMode(temporary ? .standard : .temporary) }
                    } label: {
                        Image(systemName: temporary ? "checkmark.circle.fill" : "circle.dashed")
                            .foregroundStyle(temporary ? WispTheme.accent : Color.primary)
                    }
                    .accessibilityLabel(temporary ? "Turn off temporary chat" : "Start temporary chat")
                    .disabled(current == nil)
                } else {
                    Button {
                        Haptics.shared.press()
                        withAnimation(.snappy) { _ = store.newChat() }
                        focused = false
                    } label: { Image(systemName: "square.and.pencil") }
                    .accessibilityLabel("New chat")
                }
            }
        }
        .overlay(alignment: .topLeading) {
            if KeyboardProbe.enabled {
                Text(probe.result).font(.system(size: 1)).opacity(0.01).accessibilityIdentifier("kbprobe").accessibilityLabel(probe.result)
            }
        }
        .onChange(of: focused) { _, f in
            if f { probe.start() }
        }
        .overlay(alignment: .top) {
            if let busy {
                Toast(text: busy, icon: nil, loading: true).transition(.move(edge: .top).combined(with: .opacity))
            } else if let n = notice {
                Toast(text: n, icon: "exclamationmark.circle", loading: false)
                    .onTapGesture { notice = nil }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("-picker") { showEffort = true }
            if ProcessInfo.processInfo.arguments.contains("-showUsage") { showUsage = true }
        }
        .onChange(of: store.isLoaded, initial: true) { _, ready in
            if ready && ProcessInfo.processInfo.arguments.contains("-studyHome") { store.newChat() }
        }
        #endif
        .sheet(isPresented: $showUsage) {
            NavigationStack {
                UsageView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showUsage = false } } }
            }.presentationDetents([.large])
        }
        .sheet(item: Binding(get: { exportURL.map(IdentifiedURL.init) }, set: { exportURL = $0?.url })) { item in
            ShareSheet(items: [item.url]).presentationDetents([.medium, .large])
                .onDisappear { try? FileManager.default.removeItem(at: item.url.deletingLastPathComponent()) }
        }
        .alert("Rename Chat", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if let id = store.selectedID { store.rename(id, to: newTitle) } }
        }
    }

    private func send() {
        guard !streaming else { return }
        store.send(text: draft.text, attachments: draft.attachments)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { draft.text = ""; draft.attachments = [] }
        Haptics.shared.press()
    }

    private func exportPDF(_ c: Conversation) {
        Haptics.shared.tap()
        withAnimation(.snappy) { busy = "Creating PDF" }
        Task {
            let url = await ChatExporter.pdf(c)
            withAnimation(.snappy) { busy = nil }
            if let url { Haptics.shared.success(); exportURL = url } else { Haptics.shared.error(); notice = "Couldn't create the PDF." }
        }
    }

    private func transcript(_ c: Conversation) -> String {
        c.messages.map { ($0.role == .user ? "You: " : "Wisp: ") + $0.readableText }.joined(separator: "\n\n")
    }
}

struct HeaderTitle<Actions: View>: View {
    @Binding var showUsage: Bool
    @Binding var showEffort: Bool
    @ViewBuilder var actions: () -> Actions
    @Environment(ChatStore.self) private var store
    var body: some View {
        Menu {
            Button { showUsage = true } label: { Label("Subscription & usage", systemImage: WispTheme.usageIcon) }
            Button { showEffort = true } label: { Label("Model & effort", systemImage: WispTheme.effortIcon) }
            actions()
            Menu("Space", systemImage: "square.stack") {
                Button { store.setSubject(nil) } label: { Label("No Space", systemImage: store.currentSubjectID == nil ? "checkmark" : "circle.dashed") }
                ForEach(store.subjects) { s in
                    Button { store.setSubject(s.id) } label: { Label(s.name, systemImage: store.currentSubjectID == s.id ? "checkmark" : s.icon) }
                }
            }
        } label: {
            VStack(spacing: 3) {
                Text(titleText)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.86)
                    .contentTransition(.opacity)
                HStack(spacing: 4) {
                    ProviderMark(claude: store.model.hasPrefix("claude-"), size: 13)
                    Text(store.subject(store.currentSubjectID)?.name ?? prettyModel(store.model))
                        .font(.system(size: 12, weight: .medium, design: .rounded)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                }
                .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: 260, minHeight: 44)
            .animation(.snappy, value: titleText)
            .animation(.snappy, value: store.currentSubjectID)
        }
        .tint(.primary)
    }

    var titleText: String {
        if store.selected?.isTemporary == true { return "Temporary chat" }
        if let c = store.selected, !c.messages.isEmpty { return c.title }
        return "Wisp"
    }
}

func prettyModel(_ m: String) -> String {
    var parts = m.split(separator: "-").map { $0 == "gpt" ? "GPT" : $0.capitalized }
    if parts.first == "Claude", parts.count == 4, Int(parts[3]) != nil {
        let minor = parts.removeLast()
        parts[2] += "." + minor
    }
    return parts.joined(separator: " ")
}

struct ProviderMark: View {
    let claude: Bool
    var size: CGFloat = 26
    var body: some View {
        Image(claude ? "Claude" : "ChatGPT")
            .renderingMode(.original).resizable().scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct TemporaryOptions: View {
    @Environment(ChatStore.self) private var store
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label("Temporary chat", systemImage: "circle.dashed").font(.headline)
            Text("Leaving this chat clears it. Wisp won’t save the chat or change your memories.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            Toggle(isOn: Binding(
                get: { store.selected?.chatMode == .temporaryWithMemory },
                set: { store.setChatMode($0 ? .temporaryWithMemory : .temporary) }
            )) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Use past context").font(.body.weight(.medium))
                    Text("Read saved memories and search past chats if enabled in Settings.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.tint(WispTheme.violet)
        }
        .padding(18).frame(maxWidth: 410)
        .background(.regularMaterial, in: .rect(cornerRadius: 24))
        .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(WispTheme.hairline) }
    }
}

private struct StudyHome: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var floating = false

    var body: some View {
        GeometryReader { g in
            ZStack {
                Image("Nightfall").resizable().interpolation(.none)
                    .frame(width: g.size.width, height: g.size.height)
                Image("Wisp").resizable().interpolation(.none)
                    .frame(width: 70, height: 70)
                    .shadow(color: WispTheme.violet.opacity(0.45), radius: 22)
                    .offset(y: -g.size.height * 0.085 + (floating && !reduceMotion ? -5 : 4))
                    .onAppear {
                        if !reduceMotion {
                            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { floating = true }
                        }
                    }
            }
        }
        .ignoresSafeArea(.container)
        .accessibilityHidden(true)
    }
}

// MARK: - Composer (Liquid Glass capsule that opens into a box on focus, like ChatGPT)

struct Composer: View {
    @Environment(ChatStore.self) private var store
    @Bindable var draft: Draft
    var focused: FocusState<Bool>.Binding
    var streaming: Bool
    @Binding var showEffort: Bool
    var onSend: () -> Void
    var onStop: () -> Void

    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var showCamera = false
    @State private var importError = false
    @State private var importing = false
    @State private var dictation = Dictation()
    @Namespace private var ns

    var hasContent: Bool { !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draft.attachments.isEmpty }
    var expanded: Bool { focused.wrappedValue || !draft.attachments.isEmpty || draft.text.contains("\n") || draft.text.count > 30 }
    var voice: Bool { dictation.phase != .idle }
    private var radius: CGFloat { expanded && !voice ? 26 : 28 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if voice {
                VoiceBar(dictation: dictation, onCancel: {
                    Haptics.shared.tap()
                    withAnimation(.snappy) { dictation.cancel() }
                }, onDone: { finishDictation(send: false) }, onSend: { finishDictation(send: true) })
                .padding(.horizontal, 7).padding(.vertical, 7)
                .transition(.asymmetric(insertion: .identity,
                                        removal: .opacity.combined(with: .scale(scale: 0.96))))
            } else {
                editor.transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .frame(maxWidth: .infinity)
        .background {
            shape.fill(.clear)
                .glassEffect(Glass.regular.tint(WispTheme.card.opacity(0.58)), in: shape)
        }
        .overlay { shape.stroke(focused.wrappedValue ? WispTheme.accent.opacity(0.42) : WispTheme.hairline, lineWidth: 0.85).allowsHitTesting(false) }
        .contentShape(shape)

        .padding(.horizontal, 18)
        .padding(.bottom, 2)
        .animation(.spring(response: 0.36, dampingFraction: 0.86), value: expanded)
        .animation(dictation.phase == .starting ? nil : .snappy(duration: 0.18), value: dictation.phase)
        .animation(.spring(response: 0.28, dampingFraction: 0.8), value: hasContent)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: streaming)
        .onChange(of: store.selectedID) { _, _ in dictation.cancel() }
        .onDisappear { dictation.cancel() }
        .onChange(of: expanded) { _, _ in Haptics.shared.morph() }
        .onChange(of: hasContent) { _, v in if v { Haptics.shared.select() } }
        .onChange(of: draft.text) { old, new in foldPaste(old: old, new: new) }
        .alert("Voice", isPresented: Binding(get: { dictation.error != nil }, set: { if !$0 { dictation.error = nil } })) {
            Button("OK") {}
        } message: { Text(dictation.error ?? "") }
        .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 20, matching: .images)
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                for item in items {
                    if let d = try? await item.loadTransferable(type: Data.self), let a = AttachmentFactory.image(data: d) {
                        withAnimation(.spring) { draft.attachments.append(a) }
                        Haptics.shared.tap()
                    }
                }
                photoItems = []
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.pdf, .image, .plainText, .text, .sourceCode, .json, .commaSeparatedText, .xml, .html, .data], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            let target = draft
            importing = true
            Task {
                let files = await AttachmentFactory.files(urls)
                importing = false
                withAnimation(.snappy) { target.attachments.append(contentsOf: files) }
                if files.count < urls.count { importError = true }
                if !files.isEmpty { Haptics.shared.tap() }
            }
        }
        .alert("Some files couldn’t be added", isPresented: $importError) {
            Button("OK") {}
        } message: {
            Text("Choose readable PDFs, images or plain text. Locked files and subscription exports can’t be attached.")
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { img in
                if let d = img.jpegData(compressionQuality: 0.9), let a = AttachmentFactory.image(data: d) { draft.attachments.append(a); Haptics.shared.success() }
            }
            .ignoresSafeArea()
        }
    }

    private func finishDictation(send: Bool) {
        Haptics.shared.press()
        Task {
            let chatID = store.selectedID
            let t = await dictation.finish().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, chatID == store.selectedID else { return }
            draft.text = draft.text.isEmpty ? t : draft.text + " " + t
            if send { onSend() } else { focused.wrappedValue = true }
        }
    }

    private func startDictation() {
        focused.wrappedValue = false
        Haptics.shared.press()
        Speaker.shared.stop()
        dictation.start()
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !draft.attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(draft.attachments) { a in
                            AttachmentPreview(attachment: a) {
                                Haptics.shared.tap()
                                withAnimation(.spring) { draft.attachments.removeAll { $0.id == a.id } }
                            }
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, 10).padding(.top, 10)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            // One layout whose shape changes, so the text field keeps its identity (and focus) while morphing.
            let layout = expanded ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .center, spacing: 2))
            layout {
                if !expanded { plusMenu.matchedGeometryEffect(id: "plus", in: ns) }
                field
                    .padding(.leading, expanded ? 11 : 2)
                    .padding(.trailing, expanded ? 11 : 0)
                    .padding(.top, expanded ? 8 : 0)
                    .padding(.bottom, expanded ? 6 : 0)
                HStack(spacing: 2) {
                    if expanded {
                        plusMenu.matchedGeometryEffect(id: "plus", in: ns)
                        SkillChip()
                        Spacer(minLength: 0)
                    }
                    trailing
                }
            }
            .padding(7)
        }
    }

    /// A big paste turns into a compact "Pasted text" file, like ChatGPT, instead of flooding the input.
    private func foldPaste(old: String, new: String) {
        guard new.count - old.count >= 1200 else { return }
        let pre = old.commonPrefix(with: new).count
        var suf = 0
        let o = Array(old), n = Array(new)
        while suf < o.count - pre, suf < n.count - pre, o[o.count - 1 - suf] == n[n.count - 1 - suf] { suf += 1 }
        let pasted = String(n[pre..<(n.count - suf)])
        guard pasted.count >= 1200 else { return }
        let a = Attachment(kind: .text, name: "Pasted text", mediaType: "text/plain", data: Data(pasted.utf8))
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            draft.text = old
            draft.attachments.append(a)
        }
        Haptics.shared.tap()
    }

    private var field: some View {
        TextField("Ask Wisp", text: $draft.text, axis: .vertical)
            .font(.body)
            .lineLimit(1...8)
            .focused(focused)
            .tint(WispTheme.accent)
            .frame(minHeight: expanded ? 30 : 44)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { focused.wrappedValue = true })
            .accessibilityIdentifier("composer")
    }

    private var trailing: some View {
        HStack(spacing: 2) {
            effortButton
            if !(hasContent && !expanded) && !streaming {
                iconButton("mic", label: "Dictate") { startDictation() }
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            if importing && !streaming { ProgressView().frame(width: 44, height: 44) }
            else if hasContent || streaming {
                sendButton.transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
    }

    private var sendButton: some View {
        Button {
            if streaming { Haptics.shared.press(); onStop() } else { onSend() }
        } label: {
            Image(systemName: streaming ? "stop.fill" : "arrow.up")
                .font(.system(size: streaming ? 13 : 17, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: 38, height: 38)
                .background(Circle().fill(WispTheme.accent))
                .frame(width: 44, height: 44)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(streaming ? "Stop" : "Send")
    }

    private var effortButton: some View {
        Button {
            Haptics.shared.tap()
            focused.wrappedValue = false
            showEffort = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: WispTheme.effortIcon).font(.system(size: 18, weight: .medium))
                if expanded {
                    Text(store.effort.title).font(.footnote.weight(.semibold)).lineLimit(1)
                }
            }
            .foregroundStyle(WispTheme.accent)
            .padding(.horizontal, expanded ? 10 : 8)
            .frame(height: 34)
            .background(WispTheme.accent.opacity(0.12), in: Capsule())
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityIdentifier("open-effort")
        .accessibilityLabel("Model and effort, \(store.effort.title)")
    }

    private func iconButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 18, weight: .regular)).foregroundStyle(.primary).frame(width: 44, height: 44)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(label)
    }

    private var plusMenu: some View {
        @Bindable var store = store
        return Menu {
            Button { showCamera = true } label: { Label("Camera", systemImage: "camera") }
            Button { showPhotos = true } label: { Label("Photos", systemImage: "photo.on.rectangle") }
            Button { showFiles = true } label: { Label("Files", systemImage: "paperclip") }
            Divider()
            Toggle(isOn: $store.webSearch) { Label("Web Search", systemImage: "globe") }
            Toggle(isOn: $store.pluginUI) { Label("OpenUI", systemImage: "square.on.square.squareshape.controlhandles") }
            if store.selected?.chatMode.readsContext != false {
                Toggle(isOn: $store.chatSearchEnabled) { Label("Past Chat Search", systemImage: "clock.arrow.circlepath") }
            }
            Toggle(isOn: $store.pluginCalc) { Label("Calculator", systemImage: "function") }
            Menu {
                Button { store.setSkill(nil) } label: { Label("Default", systemImage: store.currentSkillID == nil ? "checkmark" : "sparkle") }
                ForEach(store.skills) { k in
                    Button { store.setSkill(k.id) } label: { Label(k.name, systemImage: store.currentSkillID == k.id ? "checkmark" : k.icon) }
                }
            } label: { Label("Skills", systemImage: "wand.and.stars") }
            Button { showEffort = true } label: { Label("Model & Effort", systemImage: WispTheme.effortIcon) }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 21, weight: .light))
                .foregroundStyle(Color.primary)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .tint(.primary)
        .simultaneousGesture(TapGesture().onEnded { Haptics.shared.tap() })
        .accessibilityLabel("Add photos, files and tools")
    }
}

/// Springy press feedback for icon buttons.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct SkillChip: View {
    @Environment(ChatStore.self) private var store
    var body: some View {
        if let k = store.skill(store.currentSkillID) {
            Button { withAnimation(.spring) { store.setSkill(nil) } } label: {
                HStack(spacing: 5) {
                    Image(systemName: k.icon)
                    Text(k.name).lineLimit(1)
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).opacity(0.7)
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 10).frame(height: 30)
                .background(WispTheme.bubble, in: Capsule())
            }
            .buttonStyle(.plain)
            .transition(.scale.combined(with: .opacity))
        }
    }
}

struct AttachmentPreview: View {
    let attachment: Attachment
    var onRemove: () -> Void
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let t = attachment.thumbnail {
                    Image(uiImage: t).resizable().scaledToFill()
                        .frame(width: 62, height: 62)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    FileChip(name: attachment.name, subtitle: attachment.kind == .text ? lineLabel(String(decoding: attachment.data, as: UTF8.self)) : attachment.sizeLabel).frame(maxWidth: 220)
                }
            }
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(.black.opacity(0.75)))
            }
            .offset(x: 5, y: -5)
        }
        .padding(.top, 5).padding(.trailing, 5)
    }
}

func lineLabel(_ text: String) -> String {
    let n = text.split(separator: "\n", omittingEmptySubsequences: false).count
    return "\(n) line\(n == 1 ? "" : "s")"
}

enum AttachmentFactory {
    static func image(data: Data) -> Attachment? {
        guard let img = UIImage(data: data) else { return nil }
        let maxSide: CGFloat = 1568
        let scale = min(1, maxSide / max(img.size.width, img.size.height))
        let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpeg = resized.jpegData(compressionQuality: 0.85) else { return nil }
        return Attachment(kind: .image, name: "image.jpg", mediaType: "image/jpeg", data: jpeg,
                          thumbnail: resized.preparingThumbnail(of: CGSize(width: 160, height: 160 * size.height / max(size.width, 1))))
    }

    static func files(_ urls: [URL]) async -> [Attachment] {
        await Task.detached(priority: .userInitiated) { urls.compactMap(file(url:)) }.value
    }

    private static func file(url: URL) -> Attachment? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else { return nil }
        if url.pathExtension.lowercased() == "json", JSONValue.parse(data)?["access_token"] != nil { return nil }
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .image) == true { return image(data: data) }
        if type?.conforms(to: .pdf) == true {
            guard let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 else { return nil }
            return Attachment(kind: .pdf, name: url.lastPathComponent, mediaType: "application/pdf", data: data)
        }
        let utf16 = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff])
        guard let s = String(data: data, encoding: utf16 ? .utf16 : .utf8), !s.contains("\0") else { return nil }
        if s.contains("\"access_token\"") || s.contains("\"refresh_token\"") { return nil }
        return Attachment(kind: .text, name: url.lastPathComponent, mediaType: "text/plain", data: Data(s.utf8))
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    var onPick: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.onPick(img) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}


@Observable final class Draft {
    var text = ""
    var attachments: [Attachment] = []
}

/// The message list. Equatable on a cheap version key so focus/keyboard/composer changes
/// in the parent never re-render every message (that was the keyboard freeze).
///
/// Follow content growth only while the reader is at the end.
struct MessagesList: View, Equatable {
    @Environment(ChatStore.self) private var store
    let conversation: Conversation
    let version: String
    // Snapshot the conversation and stream reference together. A history row
    // must never re-read an already removed stream with an old placeholder.
    let liveReply: LiveMessage?
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var atBottom = true
    @State private var following = true
    @State private var readerScrolling = false
    @State private var jump: UUID?
    @State private var inlineState = InlineState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var cite: CiteTarget?

    static func version(_ c: Conversation) -> String {
        let l = c.messages.last
        return "\(c.id)|\(c.messages.count)|\(c.updatedAt.timeIntervalSince1970)|\(l?.isStreaming ?? false)|\(l?.error ?? "")|\(l?.blocks.count ?? 0)"
    }
    static func == (a: Self, b: Self) -> Bool { a.version == b.version && a.liveReply === b.liveReply }

    var body: some View {
        let c = conversation
        let turns = Self.turns(c.messages)
        ScrollView {
            // Keep every turn in the same keyed stack for its lifetime.
            // Moving an existing WebKit row between stacks on send could
            // leave its old backing layer behind the new conversation.
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(turns, id: \.first?.id) { turn in
                    turnView(turn, cid: c.id)
                        .fixedSize(horizontal: false, vertical: true)
                        .clipped()
                        .padding(.bottom, turn.first?.id == turns.last?.first?.id ? 0 : 28)
                }
            }
            .padding(.top, 16)
            .padding(.bottom, 12)
            // Track the actual end of the transcript. The lazy stack estimates
            // heights, and the keyboard and composer both change scroll insets.
            // An overlay keeps the marker alive without adding another row.
            .overlay(alignment: .bottom) {
                Color.clear
                    .frame(height: 32)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .onScrollVisibilityChange(threshold: 0.01) { visible in
                        atBottom = visible
                        if visible && !readerScrolling { following = true }
                    }
            }
        }
        .scrollPosition($position)
        .scrollEdgeEffectStyle(.soft, for: .vertical)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(following ? .bottom : .top, for: .sizeChanges)
        .onScrollPhaseChange { _, phase in
            if phase == .interacting {
                jump = nil
                readerScrolling = true
                following = false
            } else if phase == .idle {
                readerScrolling = false
                following = atBottom || jump != nil
            }
        }
        .onChange(of: c.messages.last?.id) { _, _ in
            guard c.messages.last?.isStreaming == true else { return }
            following = true
            position.scrollTo(edge: .bottom)
        }
        .overlay(alignment: .bottom) {
            if !atBottom && jump == nil {
                Button {
                    Haptics.shared.tap()
                    following = true
                    jump = UUID()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                        position.scrollTo(edge: .bottom)
                    }
                } label: {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("Jump to latest reply")
                .padding(.bottom, 10)
            }
        }
        .task(id: jump) {
            guard jump != nil else { return }
            // A long jump can replace estimated row heights with measured
            // ones. Settle against the true end unless the reader took over.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            if !atBottom { position.scrollTo(edge: .bottom) }
            jump = nil
        }
        .scrollDismissesKeyboard(.interactively)
        // Citation pills into the user's own documents open them at the cited page.
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == "keystone" {
                if let t = CiteTarget.from(url, in: conversation, prefix: store.spaceDocuments(conversation)) { cite = t }
                return .handled
            }
            Haptics.shared.tap()
            return .systemAction
        })
        .sheet(item: $cite) { DocumentViewer(target: $0) }
        .simultaneousGesture(TapGesture().onEnded {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        })
    }

    // A turn retains its identity from the first token through completion and subsequent sends.
    private static func turns(_ messages: [ChatMessage]) -> [[ChatMessage]] {
        var groups: [[ChatMessage]] = []
        for m in messages {
            if groups.isEmpty || m.role == .user { groups.append([m]) }
            else { groups[groups.count - 1].append(m) }
        }
        return groups
    }

    private func turnView(_ turn: [ChatMessage], cid: UUID) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(turn) { message in
                row(message, cid: cid)
                    .frame(maxWidth: 720, alignment: .leading)
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func row(_ m: ChatMessage, cid: UUID) -> some View {
        if m.role == .user {
            UserMessageView(message: m) { store.edit(cid, messageID: m.id, newText: $0) }
                .modifier(BubbleEntrance(animate: store.departingMessage == m.id))
                .onAppear { store.didPresent(m.id) }
        } else {
            AssistantRow(message: m, live: m.isStreaming ? liveReply : nil, inlineState: inlineState, canRegenerate: m.id == conversation.messages.last?.id, onRegenerate: { store.regenerate(cid) }, onSend: { store.send(text: $0, attachments: []) })
                .transition(.opacity)
        }
    }
}

/// Shown for the instant it takes to read chats from disk.
struct ChatSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            HStack { Spacer(); SkeletonLine(width: 190, height: 42, radius: 21) }
            VStack(alignment: .leading, spacing: 11) {
                SkeletonLine(width: nil, height: 13)
                SkeletonLine(width: nil, height: 13)
                SkeletonLine(width: 230, height: 13)
            }
            HStack { Spacer(); SkeletonLine(width: 140, height: 42, radius: 21) }
            VStack(alignment: .leading, spacing: 11) {
                SkeletonLine(width: nil, height: 13)
                SkeletonLine(width: 280, height: 13)
                SkeletonLine(width: nil, height: 150, radius: 22)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
    }
}


/// Animate the bubble's presentation without animating the row's height,
/// the scroll offset, or the answer that can already be arriving below it.
private struct BubbleEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived: Bool

    init(animate: Bool) { _arrived = State(initialValue: !animate) }

    func body(content: Content) -> some View {
        content
            .scaleEffect(arrived || reduceMotion ? 1 : 0.92, anchor: .bottomTrailing)
            .offset(y: arrived || reduceMotion ? 0 : 34)
            .opacity(arrived ? 1 : 0.15)
            .onAppear {
                guard !arrived else { return }
                withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(duration: 0.34, bounce: 0.12)) {
                    arrived = true
                }
            }
    }
}

/// Test-only: measures focus → keyboard fully shown (launch with -kbprobe).
@MainActor @Observable final class KeyboardProbe {
    static let enabled = ProcessInfo.processInfo.arguments.contains("-kbprobe")
    var result = "none"
    @ObservationIgnored private var t0: CFTimeInterval = 0
    @ObservationIgnored private var obs: Any?
    init() {
        guard Self.enabled else { return }
        obs = NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.t0 > 0 else { return }
                self.result += String(format: " %.3f", CACurrentMediaTime() - self.t0)
                self.t0 = 0
            }
        }
    }
    func start() { if Self.enabled { t0 = CACurrentMediaTime() } }
}


/// ChatGPT-style menu icon: two strokes, the lower one shorter.



struct IdentifiedURL: Identifiable { let url: URL; var id: String { url.absoluteString } }

/// Small glass pill under the navigation bar for progress and confirmations.
struct Toast: View {
    let text: String
    let icon: String?
    let loading: Bool
    var body: some View {
        HStack(spacing: 8) {
            if loading { ProgressView().controlSize(.small) }
            else if let icon { Image(systemName: icon).foregroundStyle(icon.contains("check") ? Color.green : Color.orange) }
            Text(text).font(.subheadline.weight(.medium)).lineLimit(2)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .glassEffect(.regular, in: .capsule)
        .padding(.top, 6)
        .padding(.horizontal, 24)
    }
}
