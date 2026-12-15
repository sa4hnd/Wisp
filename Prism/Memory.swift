import SwiftUI
import Observation

/// Long-term memory, ChatGPT-style: the model decides what's worth remembering through the
/// `memory` tool; saved memories are given to every new chat as context.
struct MemoryItem: Identifiable, Codable, Hashable {
    var id: String
    var text: String
    var createdAt = Date()
    var updatedAt = Date()
}

@MainActor @Observable
final class MemoryStore {
    static let shared = MemoryStore()

    private(set) var items: [MemoryItem] = []
    var enabled: Bool {
        get { access(keyPath: \.enabled); return UserDefaults.standard.object(forKey: "memoryEnabled") as? Bool ?? true }
        set { withMutation(keyPath: \.enabled) { UserDefaults.standard.set(newValue, forKey: "memoryEnabled") } }
    }

    private let url: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("memory.json")
    }()

    private init() {
        if let d = try? Data(contentsOf: url), let v = try? JSONDecoder().decode([MemoryItem].self, from: d) { items = v }
    }

    private let writes = DispatchQueue(label: "wisp.memory", qos: .utility)

    private func save() {
        let snapshot = items, url = url
        writes.async {
            if let d = try? JSONEncoder().encode(snapshot) { try? d.write(to: url, options: [.atomic, .completeFileProtection]) }
        }
    }

    private func nextID() -> String {
        let n = (items.compactMap { Int($0.id.dropFirst()) }.max() ?? 0) + 1
        return "m\(n)"
    }

    func delete(_ id: String) {
        withAnimation(.snappy) { items.removeAll { $0.id == id } }
        save()
    }

    func deleteAll() {
        withAnimation(.snappy) { items = [] }
        save()
    }

    /// Context block for the system prompt.
    var promptSection: String? {
        guard enabled else { return nil }
        let list = items.isEmpty ? "(nothing saved yet)" : items.map { "[\($0.id)] \($0.text)" }.joined(separator: "\n")
        return """
        ## Memory
        You have long-term memory across chats via the `memory` tool. What you currently remember about the user:
        \(list)

        Use these naturally when relevant (don't recite them). Saving is rare: most chats should save nothing. Be as selective as ChatGPT.
        Save only when BOTH are true: (1) the user stated it about themselves or explicitly asked you to remember it, and (2) it would still clearly change how you help them in a future, unrelated chat weeks from now.
        Good: their name, ongoing projects, important dates, a lasting preference ("prefers SI units", "wants answers short"), a recurring challenge they told you about.
        Never save: what they are asking about right now or the topic of a request ("summarize structural analysis" does NOT mean "studies structural analysis"), anything you inferred, task details, the content of problems, one-off preferences for this reply, anything already in the user's profile or saved, or sensitive data unless asked.
        If the user says "remember …", save it; "forget …" → delete. Update an existing entry rather than adding a near-duplicate. Each memory is one short third-person sentence. At most one memory call per reply, and don't mention it unless they asked.
        """
    }

    static let tool: JSONValue = JSONValue.parse(#"""
    {"name":"memory","description":"Save, update or delete a long-term memory about the user that should persist across chats. Only for durable, useful facts or explicit requests.","input_schema":{"type":"object","properties":{"action":{"type":"string","enum":["add","update","delete"]},"id":{"type":"string","description":"Memory id like m3, for update/delete"},"text":{"type":"string","description":"The memory, one short third-person sentence (add/update)"}},"required":["action"]}}
    """#)!

    func run(_ input: JSONValue) -> String {
        let action = input["action"]?.string ?? "add"
        let text = (input["text"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let id = input["id"]?.string ?? ""
        switch action {
        case "delete":
            guard items.contains(where: { $0.id == id }) else { return "No memory with id \(id)." }
            delete(id)
            return "Deleted \(id)."
        case "update":
            guard let i = items.firstIndex(where: { $0.id == id }), !text.isEmpty else { return "No memory with id \(id)." }
            items[i].text = text; items[i].updatedAt = Date()
            save()
            return "Updated \(id)."
        default:
            guard !text.isEmpty else { return "Nothing to save." }
            if let dup = items.first(where: { $0.text.caseInsensitiveCompare(text) == .orderedSame }) { return "Already saved as \(dup.id)." }
            let new = MemoryItem(id: nextID(), text: text)
            withAnimation(.snappy) { items.append(new) }
            save()
            return "Saved as \(new.id)."
        }
    }
}

// MARK: - Manage memory

struct MemoryView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            MemoryList()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}

struct MemoryList: View {
    @State private var memory = MemoryStore.shared
    @State private var confirmClear = false

    var body: some View {
            List {
                Section {
                    Toggle("Reference saved memories", isOn: Binding(get: { memory.enabled }, set: { memory.enabled = $0; Haptics.shared.select() }))
                } footer: {
                    Text("Wisp remembers useful details about you, like your projects, goals and how you like things explained, and uses them in future chats. It decides what to save, and you can delete anything here.")
                }
                if memory.items.isEmpty {
                    Section {
                        VStack(spacing: 10) {
                            Image(systemName: "bookmark").font(.system(size: 28, weight: .light)).foregroundStyle(.tertiary)
                            Text("No memories yet").font(.headline)
                            Text("Tell Wisp something about yourself, or ask it to remember something.")
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 24)
                    }
                } else {
                    Section("Saved memories") {
                        ForEach(memory.items.reversed()) { m in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(m.text).font(.body)
                                Text(m.updatedAt, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 3)
                            .swipeActions {
                                Button(role: .destructive) { Haptics.shared.tap(); memory.delete(m.id) } label: { Label("Delete", systemImage: "trash") }
                            }
                            .contextMenu {
                                Button { UIPasteboard.general.string = m.text } label: { Label("Copy", systemImage: "doc.on.doc") }
                                Button(role: .destructive) { memory.delete(m.id) } label: { Label("Delete", systemImage: "trash") }
                            }
                        }
                    }
                    Section {
                        Button("Delete All Memories", role: .destructive) { confirmClear = true }
                    }
                }
            }
            .navigationTitle("Memory")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Delete all memories?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Delete All", role: .destructive) { Haptics.shared.error(); memory.deleteAll() }
            } message: { Text("Wisp will forget everything it has saved about you.") }
    }
}
