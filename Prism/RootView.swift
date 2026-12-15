import SwiftUI
import WebKit

struct RootView: View {
    @Environment(ChatStore.self) private var store
    @State private var library = false
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var showEffort = false
    @State private var draft = Draft()
    @State private var savedDrafts: [UUID: Draft] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var translation: CGFloat = 0
    @Environment(\.layoutDirection) private var direction
    private var sign: CGFloat { direction == .rightToLeft ? -1 : 1 }
    private var motion: Animation { reduceMotion ? .linear(duration: 0.12) : .smooth(duration: 0.29) }

    private func setLibrary(_ open: Bool) {
        if open {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        withAnimation(motion) {
            translation = 0
            library = open
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let distance = min(360, max(200, geometry.size.width * 0.78))
            let reveal = min(1, max(0, (library ? 1 : 0) + translation / distance))
            ZStack {
                NavigationStack {
                    ChatView(draft: draft, showEffort: $showEffort) { setLibrary(true) }
                }
                .blur(radius: opaque ? 0 : max(17 * reveal, showEffort ? 11 : 0))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: showEffort)
                .offset(x: reduceMotion ? 0 : sign * 26 * reveal)
                .allowsHitTesting(!library)
                .accessibilityHidden(library)
                Group {
                    LinearGradient(colors: [WispTheme.paper.opacity(opaque ? 1 : 0.48),
                                            Color(red: 0.12, green: 0.105, blue: 0.23).opacity(opaque ? 1 : 0.29)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .ignoresSafeArea().opacity(reveal)
                        .allowsHitTesting(library)
                    SidebarView(visible: library) { setLibrary(false) }
                        .offset(x: reduceMotion ? 0 : -sign * (1 - reveal) * distance)
                        .opacity(min(1, reveal * 1.45))
                        .transition(.identity)
                        .allowsHitTesting(library)
                        .accessibilityHidden(!library)
                }
            }
            .background(WispTheme.paper.ignoresSafeArea())
            .contentShape(Rectangle())
            .gesture(LibraryPan(open: library, sign: sign) { offset, projected in
                if let projected {
                    let threshold = distance * 0.36
                    setLibrary(library ? projected > -threshold : projected > threshold)
                } else {
                    translation = offset
                }
            })
        }
        .modifier(ChatExportPresenter())
        .task(id: library) { if library { await store.refreshUsage() } }
        .sheet(isPresented: $showEffort) {
            EffortSheet()
                .presentationDetents([.height(535), .large])
                .presentationDragIndicator(.visible)
                .presentationContentInteraction(.scrolls)
        }
        .onChange(of: store.selectedID) { previous, current in
            Speaker.shared.stop()
            if let previous, !draft.text.isEmpty || !draft.attachments.isEmpty {
                savedDrafts[previous] = draft
            }
            savedDrafts = savedDrafts.filter { store.index($0.key) != nil }
            draft = current.flatMap { savedDrafts.removeValue(forKey: $0) } ?? Draft()
        }
    }
}

/// Decide the direction before claiming the gesture. Interactive replies, text
/// selection and horizontal galleries keep their own pans.
private struct LibraryPan: UIGestureRecognizerRepresentable {
    let open: Bool
    let sign: CGFloat
    let update: (CGFloat, CGFloat?) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var open = false
        var sign: CGFloat = 1

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if current is WKWebView || current is UITextView || current is UITextField || current is UISlider { return false }
                if let scroll = current as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 2 { return false }
                view = current.superview
            }
            return true
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: nil)
            return abs(v.x) > abs(v.y) * 1.5 && (open ? v.x * sign < 0 : v.x * sign > 0)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        updateUIGestureRecognizer(pan, context: context)
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.open = open
        context.coordinator.sign = sign
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let offset = sign * pan.translation(in: nil).x
        switch pan.state {
        case .began, .changed: update(offset, nil)
        case .ended: update(offset, offset + sign * pan.velocity(in: nil).x * 0.16)
        case .cancelled, .failed: update(0, 0)
        default: break
        }
    }
}

struct SidebarView: View {
    @Environment(ChatStore.self) private var store
    let visible: Bool
    var close: () -> Void
    @State private var showSettings = false
    @FocusState private var searching: Bool
    @State private var searchOpen = false
    @State private var space: Subject?
    @State private var creating: Subject?
    @State private var search = ""
    @State private var showUsage = false
    @State private var renaming: Conversation?
    @State private var newTitle = ""

    var chats: [Conversation] {
        let all = store.conversations.filter { !$0.isTemporary && !$0.messages.isEmpty }
        guard !search.isEmpty else { return all }
        return all.filter { c in
            c.title.localizedCaseInsensitiveContains(search) || c.messages.contains { $0.plainText.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        let history = chats
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !searchOpen {
                    HStack {
                        Button("Home", systemImage: "house", action: close)
                        Spacer()
                        Button("Close", systemImage: "xmark", action: close)
                            .labelStyle(.iconOnly).font(.body).foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                    }.frame(minHeight: 54)
                    Menu {
                        Button("New space", systemImage: "folder.badge.plus") {
                            creating = Subject(name: "", icon: "book", color: "blue")
                        }
                        ForEach(store.subjects) { item in
                            Button(item.name, systemImage: item.icon) { space = item }
                        }
                    } label: { Label("Spaces", systemImage: "square.stack.3d.up").frame(minHeight: 54) }
                }
                Text(searchOpen ? "Search chats" : "Chats")
                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    .padding(.top, searchOpen ? 8 : 26).padding(.bottom, 14)
                ForEach(history.filter(\.pinned) + history.filter { !$0.pinned }) { chatRow($0) }
                if !store.isLoaded { ProgressView() }
                else if searchOpen && history.isEmpty { ContentUnavailableView.search(text: search) }
                else if history.isEmpty { Text("No chats yet").font(.body).foregroundStyle(.secondary) }
            }
            .font(.title3.weight(.medium))
            .padding(.horizontal, 26).padding(.top, 12)
        }
        .scrollIndicators(.hidden)
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .onChange(of: visible) { _, open in
            if !open { searching = false; searchOpen = false; search = "" }
        }
        .scrollDismissesKeyboard(.interactively)
        // A system bar lets the soft scroll edge feather the history behind
        // the controls, including when the search keyboard is visible.
        .safeAreaBar(edge: .bottom, spacing: 0) { controls }
        .buttonStyle(.plain)
        .accessibilityAction(.escape, close)
        .sheet(item: $space) { SpaceView(spaceID: $0.id, close: close) }
        .sheet(item: $creating) { SubjectForm(subject: $0) }

        .sheet(isPresented: $showSettings) { SettingsView() }

        .sheet(isPresented: $showUsage) {
            NavigationStack {
                UsageView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showUsage = false } } }
            }
        }
        .alert("Rename Chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $newTitle)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if let r = renaming { store.rename(r.id, to: newTitle) } }
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            if searchOpen {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search chats", text: $search).focused($searching)
                        .submitLabel(.search).autocorrectionDisabled()
                    if !search.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { search = "" }.labelStyle(.iconOnly)
                    }
                }.padding(.horizontal, 18).frame(height: 52).glassEffect()
                Button("Done") { search = ""; searchOpen = false }
            } else {
                Button { store.newChat(); close() } label: {
                    Label("New", systemImage: "square.and.pencil").font(.headline)
                        .padding(.horizontal, 20).frame(minHeight: 52)
                }
                .foregroundStyle(WispTheme.paper)
                .glassEffect(.regular.tint(WispTheme.accent).interactive())
                Spacer()
                HStack(spacing: 0) {
                    Button { showUsage = true } label: {
                        UsageRing().scaleEffect(0.79).frame(width: 48, height: 52)
                    }.accessibilityHint("Show subscription usage")
                    Divider().frame(height: 20).padding(.horizontal, 3)
                    Button { searchOpen = true } label: {
                        Image(systemName: "magnifyingglass").frame(width: 44, height: 52)
                    }.accessibilityLabel("Search chats")
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape").frame(width: 44, height: 52)
                    }.accessibilityLabel("Settings")
                }.font(.title3).padding(.horizontal, 5).glassEffect()
            }
        }
        .onChange(of: searchOpen) { _, open in searching = open }
        .padding(.horizontal, 16).padding(.vertical, 8)

    }

    private func chatRow(_ c: Conversation) -> some View {
        let selected = store.selectedID == c.id
        return Button {
            store.select(c.id)
            close()
        } label: {
            HStack(spacing: 10) {
                if c.pinned { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary) }
                Text(c.title).font(.body.weight(selected ? .semibold : .regular)).lineLimit(1)
                if store.isStreaming(c.id) {
                    Circle().fill(WispTheme.accent).frame(width: 9, height: 9).accessibilityLabel("Reply in progress")
                }
                Spacer(minLength: 0)
            }.frame(minHeight: 46).contentShape(Rectangle())
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 15).fill(WispTheme.accent.opacity(0.14))
                            .padding(.horizontal, -12).padding(.vertical, 2)
                    }
                }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Button { store.togglePin(c.id) } label: { Label(c.pinned ? "Unpin" : "Pin", systemImage: c.pinned ? "pin.slash" : "pin") }
            Button { newTitle = c.title; renaming = c } label: { Label("Rename", systemImage: "pencil") }
            Menu {
                Button("None") { store.moveToSubject(c.id, nil) }
                ForEach(store.subjects) { s in
                    Button { store.moveToSubject(c.id, s.id) } label: { Label(s.name, systemImage: s.icon) }
                }
            } label: { Label("Move to Space", systemImage: "folder") }
            ChatExportMenu(chat: c)
            Divider()
            Button(role: .destructive) { withAnimation { store.delete(c.id) } } label: { Label("Delete", systemImage: "trash") }
        }
    }
}
