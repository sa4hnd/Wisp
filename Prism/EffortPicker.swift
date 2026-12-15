import SwiftUI

struct EffortSheet: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("recentGPT") private var recentGPT = APIClient.defaultModel
    @AppStorage("recentClaude") private var recentClaude = "claude-sonnet-5-5"
    private var isClaude: Bool { store.model.hasPrefix("claude-") }

    var body: some View {
        ViewThatFits(in: .vertical) {
            panel.fixedSize(horizontal: false, vertical: true)
            ScrollView { panel }.scrollIndicators(.hidden)
        }
        .frame(maxWidth: 560, maxHeight: .infinity, alignment: .top)
    }

    private var panel: some View {
        VStack(spacing: 16) {
            HStack {
                Text("Model & effort").font(.title3.bold())
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "checkmark").font(.headline).frame(width: 38, height: 38)
                        .foregroundStyle(WispTheme.paper).background(WispTheme.accent, in: Circle())
                }.accessibilityLabel("Done")
            }
            HStack(spacing: 4) {
                providerButton(claude: false)
                providerButton(claude: true)
            }
            .padding(4).background(.black.opacity(0.25), in: Capsule())
            VStack(spacing: 2) {
                ForEach(store.models.filter { $0.hasPrefix("claude-") == isClaude }, id: \.self) { model in
                    let selected = model == store.model
                    Button {
                        store.model = model
                        Haptics.shared.select()
                    } label: {
                        HStack(spacing: 12) {
                            Text(prettyModel(model)).font(.body.weight(selected ? .semibold : .regular))
                            Spacer()
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected ? WispTheme.accent : .white.opacity(0.2))
                        }
                        .padding(.horizontal, 14).frame(minHeight: 46)
                        .background(WispTheme.accent.opacity(selected ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 14))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            HStack {
                Text(store.activeAccount.title)
                Spacer()
                if let used = store.usage?.windows.map(\.used).max() {
                    Text("\(Int(max(0, 100 - used)))% left").monospacedDigit()
                }
            }.font(.footnote).foregroundStyle(.secondary)
            Divider()
            EffortControl()
        }.padding(22)
    }

    private func providerButton(claude: Bool) -> some View {
        let selected = isClaude == claude
        return Button {
            guard !selected else { return }
            if claude { recentGPT = store.model } else { recentClaude = store.model }
            let preferred = claude ? recentClaude : recentGPT
            let options = store.models.filter { $0.hasPrefix("claude-") == claude }
            if let first = options.first {
                store.model = options.contains(preferred) ? preferred : first
                Haptics.shared.select()
            }
        } label: {
            HStack(spacing: 7) {
                ProviderMark(claude: claude, size: 20)
                Text(claude ? "Claude" : "ChatGPT").font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(selected ? Color.primary : Color.white.opacity(0.75))
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(.white.opacity(selected ? 0.13 : 0), in: Capsule())
            .contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct EffortControl: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.layoutDirection) private var direction
    @GestureState private var drag: CGFloat?
    private let levels = Effort.allCases
    private var fraction: CGFloat { drag ?? CGFloat(store.effort.level) }
    private var index: Int { Int((fraction * CGFloat(levels.count - 1)).rounded()) }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Thinking effort").font(.subheadline.weight(.medium))
                Spacer()
                Text(levels[index].title).font(.subheadline.bold()).foregroundStyle(WispTheme.accent)
            }
            GeometryReader { g in
                let length = max(1, g.size.width - 48)
                let rtl = direction == .rightToLeft
                let center = 24 + length * (rtl ? 1 - fraction : fraction)
                ZStack(alignment: .leading) {
                    AnimatedShaderCapsule { time in
                        ShaderLibrary.wispEffort(.boundingRect, .float(time), .float(Float(fraction)),
                                                 .float(rtl ? 1 : 0))
                    }.frame(height: 48)
                    ForEach(levels.indices, id: \.self) { i in
                        Circle().fill(i <= index ? Color.white.opacity(0.8) : .white.opacity(0.4))
                            .frame(width: 4, height: 4).offset(x: 22 + length * CGFloat(rtl ? levels.count - 1 - i : i) / CGFloat(levels.count - 1))
                    }
                    Circle().fill(.white).frame(width: 40, height: 40)
                        .overlay {
                            Image(systemName: levels[index].symbol)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(WispTheme.userBubble)
                        }
                        .scaleEffect(drag == nil ? 1 : 1.08)
                        .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
                        .offset(x: center - 20)
                }
                .environment(\.layoutDirection, .leftToRight)
                .frame(width: g.size.width, height: 50)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($drag) { value, state, transaction in
                        transaction.animation = nil
                        let location = min(1, max(0, (value.location.x - 24) / length))
                        state = rtl ? 1 - location : location
                    }
                    .onEnded { value in
                        let end = min(1, max(0, (value.location.x - 24) / length))
                        store.effort = levels[Int(((rtl ? 1 - end : end) * CGFloat(levels.count - 1)).rounded())]
                    })
            }
            .frame(height: 50)
            .accessibilityElement().accessibilityIdentifier("effort-track").accessibilityLabel("Thinking effort").accessibilityValue(levels[index].title)
            .accessibilityAdjustableAction { direction in
                let next = index + (direction == .increment ? 1 : -1)
                if levels.indices.contains(next) { store.effort = levels[next] }
            }
            .onChange(of: index) { _, _ in Haptics.shared.select() }
            HStack { Text("Faster"); Spacer(); Text("Deeper") }.font(.caption).foregroundStyle(.secondary)
            Text(levels[index].subtitle).font(.footnote).foregroundStyle(.secondary)
                .frame(minHeight: 24).multilineTextAlignment(.center)
        }
    }
}
