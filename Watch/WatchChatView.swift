import SwiftUI
import WatchKit

private let accent = WispTheme.accent

struct WatchChatView: View {
    @Bindable var chat: WatchChatStore
    @State private var recents = false
    @State private var settings = false
    @State private var inputUnavailable = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 10) {
                    if chat.hasEarlier {
                        Button("Earlier messages") { chat.earlier() }
                            .font(.footnote).disabled(chat.busy)
                    }
                    ForEach(chat.lines) { line in
                        WatchBubble(line: line).id(line.id)
                    }
                    if chat.streaming {
                        Button { chat.stop() } label: {
                            Label("Stop", systemImage: "stop.fill")
                        }.disabled(chat.busy)
                    }
                    if let warning = chat.warning {
                        Text(warning).font(.footnote).foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                        if !chat.ready {
                            Button("Try again") { chat.refresh() }
                        }
                    } else if !chat.reachable {
                        Label("Waiting for iPhone", systemImage: "iphone")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    if !chat.streaming {
                        composer.id("composer")
                        modelButton
                    }
                }
                .padding(.horizontal, 3)
                .padding(.bottom, 12)
            }
            .onChange(of: chat.ready) { _, ready in
                if ready {
                    Task { @MainActor in
                        await Task.yield()
                        reader.scrollTo("composer", anchor: .bottom)
                    }
                }
            }
            .onChange(of: chat.lines.last?.id) { _, id in
                guard let id else { return }
                // Anchor once when a turn arrives. Never pull the Crown away
                // from someone reading the first lines of a growing answer.
                Task { @MainActor in
                    await Task.yield()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                        reader.scrollTo(id, anchor: .top)
                    }
                }
            }
        }
        .navigationTitle(chat.title)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    chat.fetchLibrary()
                    recents = true
                } label: { Image(systemName: "clock.arrow.circlepath") }
                .accessibilityLabel("Recent chats")
                .disabled(chat.busy)
            }
            if !chat.lines.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { chat.newChat() } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel("New chat").disabled(chat.busy)
                }
            }
        }
        .sheet(isPresented: $recents) {
            RecentChats(chat: chat)
        }
        .sheet(isPresented: $settings) {
            ChatSettings(chat: chat)
        }
        .privacySensitive()
    }

    private var composer: some View {
        VStack(spacing: 7) {
            if !chat.ready {
                Button(action: dictate) {
                    Label("Dictate", systemImage: "mic.fill")
                        .font(.system(.body, design: .rounded, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background { WatchSurface(name: "badge-plus", tint: accent) }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Review the transcription before sending.")
            }
            TextField(chat.lines.isEmpty ? "Type a message" : "Type a reply", text: $chat.draft, axis: .vertical)
                .lineLimit(1...5)
                .accessibilityLabel(chat.ready ? "Edit message" : "Type a message")
            if chat.ready {
                HStack(spacing: 6) {
                    Button { chat.draft = "" } label: { Image(systemName: "xmark") }
                        .frame(width: 44).accessibilityLabel("Clear draft")
                    Button { chat.send() } label: {
                        if chat.busy { ProgressView() }
                        else { Label("Send", systemImage: "arrow.up") }
                    }
                    .tint(accent)
                }
            }
            if inputUnavailable {
                Text("Tap the text field and choose the microphone.").font(.caption2)
            }
        }.disabled(chat.busy)
    }

    private func dictate() {
        guard let controller = WKApplication.shared().visibleInterfaceController else {
            inputUnavailable = true
            return
        }
        inputUnavailable = false
        controller.presentTextInputController(withSuggestions: nil, allowedInputMode: .plain) { values in
            guard let words = values?.first as? String, !words.isEmpty else { return }
            Task { @MainActor in chat.draft = words }
        }
    }

    private var modelButton: some View {
        Button {
            chat.fetchLibrary()
            settings = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "slider.horizontal.3").foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(chat.currentModel).font(.caption.weight(.medium))
                    if let effort = chat.currentEffort {
                        Text("\(effort) effort").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(chat.busy)
    }
}

private struct WatchBubble: View {
    let line: WatchChat.Line

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if line.user {
                Text(verbatim: line.text)
                    .padding(.horizontal, 11).padding(.vertical, 8)
                    .background(WispTheme.userBubble, in: RoundedRectangle(cornerRadius: 16))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.leading, 12)
            } else {
                if !line.text.isEmpty {
                    Text(markdown).lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let status = line.activity {
                    HStack(spacing: 6) {
                        WatchSurface(name: "badge-plus", tint: accent).frame(width: 16, height: 16)
                        Text(status).font(.footnote).foregroundStyle(accent)
                    }
                }
                if let error = line.error { Text(error).font(.footnote).foregroundStyle(.orange) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(line.user ? "You" : "Wisp"). \(line.text) \(line.activity ?? "") \(line.error ?? "")")
    }

    private var markdown: AttributedString {
        let source = line.text.replacingOccurrences(of: #"(?m)^#{1,6} (.+)$"#, with: "**$1**", options: .regularExpression)
        return (try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(line.text)
    }
}

private struct RecentChats: View {
    let chat: WatchChatStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Button {
                    chat.newChat()
                    dismiss()
                } label: { Label("New chat", systemImage: "square.and.pencil").foregroundStyle(accent) }
                if let library = chat.library {
                    if library.recent.isEmpty { Text("No saved chats yet.").font(.footnote) }
                    ForEach(library.recent) { recent in
                        Button {
                            chat.open(recent.id)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(recent.title).lineLimit(2)
                                Text(recent.updated, style: .relative).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                } else if let warning = chat.warning { Text(warning).font(.footnote) }
                else { ProgressView() }
            }.navigationTitle("Recents")
        }
    }
}

private struct ChatSettings: View {
    @Bindable var chat: WatchChatStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let library = chat.library {
                    Section("Model") {
                        choices(library.models, selection: $chat.model, fallback: library.model)
                    }
                    Section("Effort") {
                        choices(library.efforts, selection: $chat.effort, fallback: library.effort)
                    }
                    Section {
                        Button("Use iPhone defaults") {
                            chat.model = nil
                            chat.effort = nil
                            dismiss()
                        }
                    } footer: {
                        Text("Watch chats are saved on your iPhone, even when your iPhone defaults to temporary chats.")
                    }
                } else if let warning = chat.warning { Text(warning).font(.footnote) }
                else { ProgressView() }
            }.navigationTitle("Model & effort")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }

    private func choices(_ items: [WatchChat.Choice], selection: Binding<String?>, fallback: String) -> some View {
        ForEach(items) { choice in
            let selected = choice.id == (selection.wrappedValue ?? fallback)
            Button {
                selection.wrappedValue = choice.id
            } label: {
                HStack {
                    Text(choice.name)
                    Spacer(minLength: 2)
                    if selected { Image(systemName: "checkmark").foregroundStyle(accent) }
                }
            }.accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}
