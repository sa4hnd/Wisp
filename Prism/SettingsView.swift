import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var showEffort = false
    @State private var confirmDelete = false
    @State private var voiceKey = AssemblyAI.key
    @State private var keyError = false
    @AppStorage("haptics") private var haptics = true
    @AppStorage("liveActivities") private var liveActivities = true

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                Section {
                    NavigationLink { UsageView() } label: { UsageLabel() }
                    NavigationLink { NewChatDefaultsView() } label: {
                        PluginLabel(title: "New Chat Defaults", detail: "Model, reasoning effort and chat mode",
                                    icon: "square.and.pencil", color: WispTheme.accent)
                            .padding(.vertical, 5)
                    }
                }

                Section {
                    Toggle(isOn: $store.showThinking) { Label("Show Thinking", systemImage: WispTheme.effortIcon) }
                    Toggle(isOn: $store.summarizeLongChats) { Label("Summarize Long Chats", systemImage: "text.alignleft") }
                } header: { Text("Responses") } footer: {
                    Text(store.summarizeLongChats
                         ? "Older turns may be summarized for the model. Original messages and files stay on this device."
                         : "Wisp sends the full chat and attachments. If they exceed the model’s context limit, you’ll see a warning. Prompt caching reuses matching input without shortening it.")
                }

                Section {
                    Toggle(isOn: $store.webSearch) { PluginLabel(title: "Web Search", detail: "Search the web with sources", icon: "globe", color: WispTheme.accent) }
                    Toggle(isOn: $store.chatSearchEnabled) { PluginLabel(title: "Past Chat Search", detail: "Automatically find relevant excerpts when asked", icon: "clock.arrow.circlepath", color: WispTheme.accent) }
                    Toggle(isOn: $store.pluginUI) { PluginLabel(title: "OpenUI", detail: "Interactive diagrams, controls and charts", icon: "square.on.square.squareshape.controlhandles", color: WispTheme.accent) }
                    Toggle(isOn: $store.pluginCalc) { PluginLabel(title: "Calculator", detail: "On-device calculations", icon: "function", color: WispTheme.accent) }
                } header: { Text("Tools") } footer: { Text("Web search runs with the selected provider. OpenUI and the calculator run on this device.") }

                Section {
                    SecureField("AssemblyAI API key", text: $voiceKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: voiceKey) { _, value in
                            keyError = !AssemblyAI.saveKey(value.trimmingCharacters(in: .whitespacesAndNewlines))
                        }
                    if keyError { Text("Couldn’t save the voice key in Keychain.").foregroundStyle(.orange) }
                    Picker("Voice", selection: $store.ttsVoice) {
                        ForEach(["aai-kyla", "aai-nancy", "aai-hailey", "aai-nelson", "aai-peter", "aai-ernest"], id: \.self) { Text($0.replacingOccurrences(of: "aai-", with: "").capitalized).tag($0) }
                    }
                } header: { Text("Voice · AssemblyAI") } footer: { Text("Dictation and read-aloud use AssemblyAI.") }

                Section("Workspace") {
                    NavigationLink { SubjectsEditor() } label: {
                        LabeledContent { Text("\(store.subjects.count)") } label: { Label("Spaces", systemImage: "square.stack") }
                    }
                    NavigationLink { SkillsEditor() } label: {
                        LabeledContent { Text("\(store.skills.count)") } label: { Label("Skills", systemImage: "wand.and.stars") }
                    }
                }

                Section {
                    NavigationLink { MemoryList() } label: {
                        LabeledContent { Text(MemoryStore.shared.enabled ? "\(MemoryStore.shared.items.count)" : "Off") } label: { Label("Memory", systemImage: "bookmark") }
                    }
                    Toggle(isOn: $haptics) { Label("Haptics", systemImage: "iphone.radiowaves.left.and.right") }
                    Toggle(isOn: $liveActivities) { Label("Live Activities", systemImage: "platter.filled.top.iphone") }
                    TextField("About you", text: $store.aboutMe, axis: .vertical).lineLimit(2...6)
                } header: { Text("Personalization") } footer: { Text("Shared with the AI so answers fit your level.") }

                Section("Custom Instructions") {
                    TextField("e.g. Keep replies brief and use examples", text: $store.systemPrompt, axis: .vertical).lineLimit(3...8)
                }

                Section {
                    Button("Delete All Chats", role: .destructive) { confirmDelete = true }
                        .disabled(!store.isLoaded)
                } footer: {
                    Text("Wisp \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")").frame(maxWidth: .infinity).padding(.top, 8)
                }
            }
            .scrollContentBackground(.hidden)
            .background(WispTheme.paper)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Delete all chats?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete All", role: .destructive) { store.deleteAll() }
            } message: { Text("This can't be undone.") }
            .task { await store.refreshUsage() }
        }
    }
}

struct PluginLabel: View {
    let title: String, detail: String, icon: String, color: Color
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 16, weight: .regular)).foregroundStyle(color).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct NewChatDefaultsView: View {
    @Environment(ChatStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Picker("Model", selection: $store.defaultChatModel) {
                    Text("Last used").tag(String?.none)
                    if let model = store.defaultChatModel, !store.models.contains(model) {
                        Text("\(prettyModel(model)) (unavailable)").tag(model).disabled(true)
                    }
                    ForEach([false, true], id: \.self) { claude in
                        Section(claude ? "Claude" : "Codex") {
                            ForEach(store.models.filter { $0.hasPrefix("claude-") == claude }, id: \.self) { model in
                                Text(prettyModel(model)).tag(model)
                            }
                        }
                    }
                }
                Picker("Reasoning effort", selection: $store.defaultChatEffort) {
                    Text("Last used").tag(Effort?.none)
                    ForEach(Effort.allCases) { effort in
                        Text(effort.title).tag(effort)
                    }
                }
            } footer: {
                Text("Last used keeps your most recent choice. You can change the model and effort in any chat.")
            }
            .pickerStyle(.navigationLink)
            .listRowBackground(WispTheme.card)

            CodexPrioritySection()

            Section {
                Picker("Chat mode", selection: $store.defaultChatMode) {
                    Label("Standard", systemImage: "bubble.left").tag(ChatMode.standard)
                    Label("Temporary", systemImage: "circle.dashed").tag(ChatMode.temporary)
                    Label("Temporary with past context", systemImage: "clock.arrow.circlepath")
                        .tag(ChatMode.temporaryWithMemory)
                }
                .pickerStyle(.inline)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(modeDescription)
                    Text("This mode applies to new chats on iPhone. Apple Watch chats are always saved.")
                }
            }
            .listRowBackground(WispTheme.card)
        }
        .scrollContentBackground(.hidden)
        .background(WispTheme.paper)
        .tint(WispTheme.accent)
        .navigationTitle("New Chat Defaults")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var modeDescription: String {
        switch store.defaultChatMode {
        case .standard:
            "Wisp saves chats in your history and follows your memory and past chat search settings."
        case .temporary:
            "Wisp clears the chat when you leave. It won’t read or update memories or search past chats."
        case .temporaryWithMemory:
            "Wisp clears the chat when you leave and won’t update memories. It can read memories and search past chats when enabled."
        }
    }
}

// MARK: - Subjects

struct SubjectsEditor: View {
    @Environment(ChatStore.self) private var store
    @State private var editing: Subject?
    var body: some View {
        List {
            ForEach(store.subjects) { s in
                Button { editing = s } label: {
                    HStack(spacing: 12) {
                        SpaceIcon(space: s, size: 30)
                        VStack(alignment: .leading) {
                            Text(s.name).foregroundStyle(.primary)
                            if !s.instructions.isEmpty { Text(s.instructions).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        }
                    }
                }
            }
            .onDelete { idx in for i in idx { store.deleteSpace(store.subjects[i].id) } }
            .onMove { store.subjects.move(fromOffsets: $0, toOffset: $1) }
        }
        .navigationTitle("Spaces")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
            ToolbarItem(placement: .topBarTrailing) {
                Button { editing = Subject(name: "", icon: "book", color: Palette.keys.randomElement()!) } label: { Image(systemName: "plus") }
            }
        }
        .sheet(item: $editing) { s in SubjectForm(subject: s) }
    }
}

struct SubjectForm: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var subject: Subject

    init(subject: Subject) {
        _subject = State(initialValue: subject)
    }

    let icons = ["book", "books.vertical", "function", "drop", "scope", "building.2", "mountain.2", "square.stack.3d.down.right", "ruler", "hammer", "bolt", "atom", "globe.europe.africa", "chart.bar", "cube", "map", "road.lanes", "water.waves", "wind", "leaf", "flask", "pencil.and.ruler", "triangle", "sum"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        SpaceIcon(space: subject, size: 72)
                            .animation(.snappy, value: subject)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                    TextField("Space name, e.g. Travel plans", text: $subject.name)
                }
                Section("Colour") {
                    HStack(spacing: 0) {
                        ForEach(Palette.keys, id: \.self) { k in
                            Circle().fill(Palette.color(k)).frame(width: 26, height: 26)
                                .overlay(Circle().stroke(Color.primary, lineWidth: subject.color == k ? 2.5 : 0).padding(-4))
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .contentShape(Rectangle())
                                .onTapGesture { Haptics.shared.select(); subject.color = k }
                        }
                    }
                }
                Section("Icon") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 14) {
                        ForEach(icons, id: \.self) { i in
                            Image(systemName: i).font(.title3)
                                .frame(width: 40, height: 40)
                                .background(subject.icon == i ? subject.tint.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 10))
                                .foregroundStyle(subject.icon == i ? subject.tint : .secondary)
                                .onTapGesture { Haptics.shared.select(); subject.icon = i }
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section {
                    TextField("Topics, references, preferred format…", text: $subject.instructions, axis: .vertical).lineLimit(3...8)
                } header: { Text("Instructions") } footer: { Text("Every chat in this space follows these. Add space files from the space page.") }
            }
            .navigationTitle(store.subjects.contains { $0.id == subject.id } ? "Edit Space" : "New Space")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let i = store.subjects.firstIndex(where: { $0.id == subject.id }) { store.subjects[i] = subject }
                        else { store.subjects.append(subject) }
                        dismiss()
                    }
                    .disabled(subject.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

// MARK: - Skills

struct SkillsEditor: View {
    @Environment(ChatStore.self) private var store
    @State private var editing: Skill?
    var body: some View {
        List {
            Section("Built-in") {
                ForEach(Skill.builtins) { k in skillRow(k) }
            }
            Section {
                ForEach(store.customSkills) { k in
                    Button { editing = k } label: { skillRow(k) }
                }
                .onDelete { store.customSkills.remove(atOffsets: $0) }
                Button { editing = Skill(id: UUID().uuidString, name: "", icon: "wand.and.stars", detail: "", prompt: "") } label: {
                    Label("New Skill", systemImage: "plus")
                }
            } header: { Text("Your Skills") } footer: { Text("A skill is a reusable instruction you can switch on from the composer, e.g. \"Review my writing\".") }
        }
        .navigationTitle("Skills")
        .sheet(item: $editing) { k in SkillForm(skill: k) }
    }

    private func skillRow(_ k: Skill) -> some View {
        HStack(spacing: 12) {
            Image(systemName: k.icon).foregroundStyle(.primary).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(k.name).foregroundStyle(.primary)
                Text(k.detail.isEmpty ? k.prompt : k.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }
}

struct SkillForm: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var skill: Skill

    init(skill: Skill) {
        _skill = State(initialValue: skill)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $skill.name)
                    TextField("Short description", text: $skill.detail)
                    TextField("SF Symbol (e.g. brain.head.profile)", text: $skill.icon).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section("Instructions") {
                    TextField("How should the AI behave?", text: $skill.prompt, axis: .vertical).lineLimit(5...14)
                }
            }
            .navigationTitle(skill.name.isEmpty ? "New Skill" : skill.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let i = store.customSkills.firstIndex(where: { $0.id == skill.id }) { store.customSkills[i] = skill }
                        else { store.customSkills.append(skill) }
                        dismiss()
                    }
                    .disabled(skill.name.isEmpty || skill.prompt.isEmpty)
                }
            }
        }
    }
}

struct UsageLabel: View {
    @Environment(ChatStore.self) private var store
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: WispTheme.usageIcon).font(.title2).foregroundStyle(WispTheme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text("Subscription & usage").font(.headline)
                if let first = store.usage?.windows.max(by: { $0.used < $1.used }) {
                    Text("\(store.activeAccount.title) · \(first.label) · \(first.used.formatted())% used").font(.caption).foregroundStyle(.secondary)
                } else { Text("Manage accounts").font(.caption).foregroundStyle(.secondary) }
            }
        }.padding(.vertical, 5)
    }
}

struct UsageView: View {
    @Environment(ChatStore.self) private var store
    @AppStorage(Subscription.claudePlanKey) private var claudeBadge = "Max"

    private func badge(for account: Account) -> String {
        account.badge(usage: store.limits[account], claudePlan: claudeBadge)
    }

    @State private var editingClaude = false
    @State private var updatedClaude = false
    @State private var importing = false
    @State private var removing: Account?
    @State private var failure: String?
    private func dollars(_ cost: Double?) -> String {
        guard let cost else { return "—" }
        if cost > 0 && cost < 0.001 { return "<$0.001" }
        return cost.formatted(.currency(code: "USD").precision(.fractionLength(cost > 0 && cost < 1 ? 3 : 2)).locale(Locale(identifier: "en_US")))
    }

    var body: some View {
        let ledger = UsageLedger.shared
        let plans = (store.preferredCodex.codexOrder + [.claude]).filter { store.connected.contains($0) }
        let prices = plans.compactMap { Usage.monthlyPrice(for: badge(for: $0)) }
        List {
            CodexPrioritySection()
            ForEach(plans) { account in
                Section {
                    PlanCard(account: account, badge: badge(for: account), disconnect: { removing = account }, replaceToken: {
                        updatedClaude = false
                        editingClaude = true
                    }, verified: account == .claude && updatedClaude)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } footer: {
                    if account == plans.last, !prices.isEmpty {
                        HStack(alignment: .firstTextBaseline) {
                            Text("US web list prices, before tax")
                            Spacer()
                            if prices.count == plans.count {
                                Text("$\(prices.reduce(0, +))/mo")
                                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                                    .foregroundStyle(.primary)
                                    .accessibilityLabel("Total plan value, \(prices.reduce(0, +)) US dollars per month")
                            }
                        }.font(.footnote)
                    }
                }
            }
            if store.connected.isEmpty && !store.checkingUsage {
                ContentUnavailableView("No plans connected", systemImage: WispTheme.usageIcon,
                                       description: Text("Add a subscription below to see your limits and reset times."))
                    .listRowBackground(Color.clear)
            }
            Section {
                let columns = [GridItem(.adaptive(minimum: 128), spacing: 18, alignment: .leading)]
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                    ForEach([true, false], id: \.self) { today in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(today ? "Today" : "Last 30 days").font(.subheadline).foregroundStyle(.secondary)
                            Text(dollars(ledger.estimate(today: today)))
                                .font(.system(.title2, design: .rounded, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(today ? WispTheme.accent : Color.primary)
                                .lineLimit(1).minimumScaleFactor(0.75)
                        }
                    }
                }.padding(.vertical, 6)
                if let usage = ledger.latest {
                    DisclosureGroup {
                        LabeledContent("Estimated cost", value: dollars(usage.usd))
                        LabeledContent("Input tokens", value: usage.input.formatted())
                        LabeledContent("Cached input", value: usage.cached?.formatted() ?? "Not reported")
                        if usage.written > 0 { LabeledContent("Cache writes", value: usage.written.formatted()) }
                        if usage.searches > 0 { LabeledContent("Web searches", value: usage.searches.formatted()) }
                        LabeledContent("Output tokens", value: usage.output.formatted())
                        Text("Cached tokens count toward input. One reply can include multiple requests.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Latest request").foregroundStyle(.primary)
                            Text("\(usage.account) · \(usage.model)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: { Text("Estimated API cost").textCase(nil) }
            footer: {
                VStack(alignment: .leading, spacing: 5) {
                    if ledger.latest == nil && ledger.missing == 0 { Text("Tracking starts with your next reply.") }
                    Text("Based on API rates for activity on this device. Your subscription bill is separate.")
                    if ledger.missing > 0 { Text("\(ledger.missing) requests excluded due to missing usage or pricing.") }
                }
            }.listRowBackground(WispTheme.card)
            if let failure { Text(failure).foregroundStyle(.secondary) }
            Section {
                claudeTokenButton
                Button { importing = true } label: { Label("Import subscription JSON", systemImage: "doc.badge.plus") }
            } header: { Text("Manage plans").textCase(nil) }
            footer: { Text("Importing replaces the matching plan in this device’s Keychain. Disconnecting keeps your chats.") }
            .disabled(store.checkingUsage)
            .listRowBackground(WispTheme.card)
        }
        .listSectionSpacing(14)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: claudeBadge) { WatchPublisher.shared.publish() }
        .task(id: store.connected.contains(.claude)) {
            if store.connected.contains(.claude) { await Subscription.claude.refreshClaudePlanIfNeeded() }
        }
        .scrollContentBackground(.hidden)
        .background(WispTheme.paper)
        .tint(WispTheme.accent)
        .navigationTitle("Usage")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { Task { failure = nil; await store.refreshUsage(force: true) } } label: {
                    if store.checkingUsage { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }.accessibilityLabel("Refresh usage").disabled(store.checkingUsage)
            }
        }
        .task { await store.refreshUsage() }
        .task(id: store.usageRetryDates) {
            guard let next = store.usageRetryDates.min(by: { $0.value < $1.value }) else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, next.value.timeIntervalSinceNow)))
                while store.checkingUsage { try await Task.sleep(for: .milliseconds(250)) }
                try Task.checkCancellation()
                guard store.usageRetryDates[next.key] == next.value else { return }
                await store.refreshUsage(force: true, only: next.key)
            } catch { return }
        }
        .refreshable { await store.refreshUsage(force: true) }
        .confirmationDialog("Remove this subscription from this device?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { account in
            Button("Disconnect \(account.title)", role: .destructive) {
                Task {
                    do {
                        try await account.client.disconnect()
                        if account == .claude { updatedClaude = false }
                        if account == .claude && store.model.hasPrefix("claude-") { store.model = APIClient.defaultModel }
                        failure = nil
                        await store.refreshUsage()
                        await store.loadModels()
                    } catch { failure = error.localizedDescription }
                }
            }
        }
        .sheet(isPresented: $editingClaude) {
            ClaudeTokenSheet(replacing: store.connected.contains(.claude)) {
                failure = nil
                updatedClaude = true
                store.connected.insert(.claude)
                store.usageErrors[.claude] = nil
                Task {
                    await store.refreshUsage(force: true, only: .claude)
                    await store.loadModels()
                }
            }.presentationDetents([.medium, .large])
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            Task {
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf: url)
                    let account = try Account.identify(data)
                    try await account.client.connect(data)
                    failure = nil
                    store.limits[account] = nil
                    if account == .claude {
                        updatedClaude = false
                        Task { await account.client.refreshClaudePlanIfNeeded() }
                    }
                    await store.refreshUsage()
                    await store.loadModels()
                } catch { failure = error.localizedDescription }
            }
        }
    }
    @ViewBuilder private var claudeTokenButton: some View {
        Button {
            updatedClaude = false
            editingClaude = true
        } label: {
            Label(store.connected.contains(.claude) ? "Replace Claude token" : "Add Claude token",
                  systemImage: "key.horizontal")
                .font(.body.weight(.medium))
                .frame(minHeight: 44)
        }
        .buttonStyle(.borderless)
        .disabled(store.checkingUsage)
    }
}

private struct CodexPrioritySection: View {
    @Environment(ChatStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Section {
            Picker("Use first", selection: $store.preferredCodex) {
                Text(Account.pro.title).tag(Account.pro)
                Text(Account.plus.title).tag(Account.plus)
            }
            .pickerStyle(.menu)
            .accessibilityLabel("Preferred Codex plan")
        } header: {
            Text("Codex priority").textCase(nil)
        } footer: {
            Text("If this plan fails before a reply starts, Wisp tries the other Codex plan if connected. Claude models use only your Claude subscription.")
        }
        .listRowBackground(WispTheme.card)
    }
}

private struct ClaudeTokenSheet: View {
    let replacing: Bool
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var verifying = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Claude Code OAuth token", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .privacySensitive()
                        .focused($focused)
                        .disabled(verifying)
                        .submitLabel(.done)
                        .onSubmit { submit() }
                        .onChange(of: token) { error = nil }
                } header: {
                    Label("Claude", systemImage: "key.horizontal").textCase(nil)
                } footer: {
                    Text(replacing
                         ? "Paste a fresh token for the same account. Wisp verifies it with Anthropic before replacing the token in Keychain."
                         : "Paste your Claude Code token. Wisp verifies it with Anthropic and saves it in this device’s Keychain.")
                }
                .listRowBackground(WispTheme.card)
                if let error {
                    Text(error).font(.callout).foregroundStyle(.orange).listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .background(WispTheme.paper)
            .navigationTitle(replacing ? "Replace Claude token" : "Add Claude token")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { token = ""; dismiss() }.disabled(verifying)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: submit) {
                        if verifying { ProgressView() } else { Text("Save") }
                    }.disabled(verifying || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { focused = true }
            .onDisappear { token = "" }
            .interactiveDismissDisabled(verifying)
        }
    }

    private func submit() {
        guard !verifying, !token.isEmpty else { return }
        verifying = true
        error = nil
        Task {
            defer { verifying = false }
            do {
                try await Subscription.claude.replaceClaudeToken(token)
                token = ""
                Haptics.shared.success()
                saved()
                dismiss()
            } catch {
                self.error = (error as? APIError)?.message ?? "Couldn’t verify the token. Check your connection and try again."
            }
        }
    }
}

struct UsageRing: View {
    @Environment(ChatStore.self) private var store
    var body: some View {
        let used = store.usage?.windows.map(\.used).max()
        let left = max(0, min(100, 100 - (used ?? 100)))
        ZStack {
            Circle().stroke(WispTheme.accent.opacity(0.15), lineWidth: 4)
            Circle().trim(from: 0, to: left/100)
                .stroke(left <= 10 ? Color.orange : WispTheme.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if used != nil {
                Text("\(Int(left))%").font(.system(size: 11, weight: .bold, design: .rounded)).monospacedDigit()
            } else { Image(systemName: WispTheme.usageIcon) }
        }
        .frame(width: 40, height: 40).padding(3)
        .accessibilityLabel(used == nil ? "Usage" : "\(store.activeAccount.title), \(Int(left)) percent remaining")
    }
}

private struct UsageRetryNotice: View {
    let retry: Date
    let cached: Bool
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { tick in
            let remaining = max(0, Int(ceil(retry.timeIntervalSince(tick.date))))
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "clock.arrow.circlepath")
                if remaining == 0 {
                    Text("Updating usage…")
                } else {
                    let delay = Duration.seconds(remaining).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
                    Text(cached ? "Showing last known usage. Retrying in \(delay)." : "Usage refresh limited. Retrying in \(delay).")
                        .monospacedDigit()
                }
            }
            .font(.footnote).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct PlanCard: View {
    @Environment(ChatStore.self) private var store
    let account: Account
    let badge: String
    let disconnect: () -> Void
    let replaceToken: () -> Void
    let verified: Bool

    private var tint: Color {
        switch account {
        case .pro: Color(red: 1, green: 0.81, blue: 0.37)
        case .claude: Color(red: 1, green: 0.63, blue: 0.45)
        case .plus: WispTheme.accent
        }
    }

    private var provider: some View {
        Text(account == .claude ? "Claude" : "Codex")
            .font(.system(.title3, design: .rounded, weight: .bold))
    }

    var body: some View {
        let usage = store.limits[account]
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ProviderMark(claude: account == .claude, size: 27)
                    .frame(width: 40, height: 40)
                    .background(.white.opacity(0.065), in: .rect(cornerRadius: 13))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        provider.fixedSize()
                        PlanBadge(tint: tint, title: badge).fixedSize()
                        Spacer(minLength: 0)
                        price.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        provider
                        PlanBadge(tint: tint, title: badge)
                        price
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                Menu {
                    Text("\(account.title) · \(account.purpose(preferredCodex: store.preferredCodex))")
                    if let usage {
                        Text("Updated \(usage.checked.formatted(date: .abbreviated, time: .shortened))")
                    }
                    if account == .claude {
                        Button("Replace Claude token", systemImage: "key.horizontal", action: replaceToken)
                    }
                    Button("Disconnect", systemImage: "minus.circle", role: .destructive, action: disconnect)
                } label: {
                    Image(systemName: "ellipsis").font(.body.bold()).foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .padding(.trailing, -10)
                .accessibilityLabel("Manage \(account.title)")
                .disabled(store.checkingUsage)
            }
            if let usage {
                ForEach(Array(usage.windows.enumerated()), id: \.offset) { _, window in
                    UsageMeter(window: window, tint: tint)
                }
                if usage.windows.isEmpty { Text("No usage limits reported.").font(.subheadline) }
            } else if store.checkingUsage {
                ProgressView("Checking limits…").font(.subheadline)
            }
            if account == .claude {
                ClaudeCreditsRow(credits: usage?.extraUsage)
            }
            if let retry = store.usageRetryDates[account] {
                UsageRetryNotice(retry: retry, cached: usage != nil)
            }
            if let issue = store.usageErrors[account] {
                Text(issue).font(.footnote).foregroundStyle(.orange)
            }
            if verified {
                Label("Claude account verified", systemImage: "checkmark.circle.fill")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 19)
        .background {
            let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
            shape.fill(WispTheme.card)
                .overlay(shape.fill(LinearGradient(colors: [tint.opacity(0.09), .clear], startPoint: .topLeading, endPoint: .center)))
                .overlay(shape.strokeBorder(WispTheme.hairline))
        }
    }

    @ViewBuilder private var price: some View {
        if let dollars = Usage.monthlyPrice(for: badge) {
            Text("$\(dollars)/mo")
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.85))
                .accessibilityLabel("\(dollars) US dollars per month")
        }
    }
}

private struct ClaudeCreditsRow: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var visitingClaude = false
    let credits: Usage.ExtraUsage?

    var body: some View {
        Button {
            visitingClaude = true
            openURL(URL(string: "https://claude.ai/settings/usage")!)
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Usage credits").font(.subheadline.weight(.medium))
                    if let credits {
                        let money = FloatingPointFormatStyle<Double>.Currency(code: credits.currency)
                        let amounts = [
                            credits.spent.map { "\($0.formatted(money)) spent" },
                            credits.limit.map { "\($0.formatted(money)) monthly cap" }
                        ].compactMap { $0 }
                        if !amounts.isEmpty {
                            Text(amounts.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
                Text(credits?.status.rawValue ?? "Manage")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WispTheme.accent)
                Image(systemName: "arrow.up.right").font(.caption.bold()).foregroundStyle(WispTheme.accent)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens usage settings on Claude’s website.")
        .onChange(of: phase) { _, newPhase in
            guard visitingClaude, newPhase == .active else { return }
            visitingClaude = false
            Task { await store.refreshUsage(force: true, only: .claude) }
        }
    }
}

private struct UsageMeter: View {
    let window: Usage.Window
    let tint: Color

    private var reset: some View {
        Group {
            if let date = window.reset {
                Text("Resets \(date.formatted(.dateTime.month(.abbreviated).day().hour().minute()))")
                    .font(.caption).foregroundStyle(.primary.opacity(0.72))
            }
        }
    }

    var body: some View {
        let left = min(100, max(0, 100 - window.used))
        let style = AllowanceStyle(remaining: left, tint: tint)
        let label = Text(window.label).font(.subheadline.weight(.medium))
        let remaining = left < 0.1 ? "<0.1" : left.formatted(.number.precision(.fractionLength(0...1)))
        let value = Text(left == 0 ? "Limit reached" : "\(remaining)% left")
            .font(.system(.subheadline, design: .rounded, weight: .semibold))
            .monospacedDigit().foregroundStyle(style.tint)
        VStack(alignment: .leading, spacing: 7) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    label.fixedSize()
                    reset.fixedSize()
                    Spacer(minLength: 0)
                    value.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    label
                    value
                    reset
                }
            }
            AllowanceBar(style: style, windowSeconds: window.seconds)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(window.used.formatted()) percent used")
    }
}
