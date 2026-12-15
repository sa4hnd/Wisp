import SwiftUI

private let violet = WispTheme.accent

struct WatchUsageView: View {
    let store: WatchUsageStore

    var body: some View {
        TimelineView(.everyMinute) { tick in
            content(at: tick.date)
        }
    }

    private func content(at now: Date) -> some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if let notice = store.notice {
                    Label(notice, systemImage: "iphone.slash")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if let snapshot = store.snapshot, !snapshot.plans.isEmpty {
                    ForEach(snapshot.plans) { plan in
                        WatchPlanCard(plan: plan, now: now)
                    }
                    Costs(snapshot: snapshot, now: now)
                    Text("Synced \(snapshot.sent.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption2).foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "iphone.and.arrow.forward").font(.title2).foregroundStyle(violet)
                        Text(store.snapshot == nil ? "Open Wisp on iPhone to sync usage." : "Connect a plan in Wisp on iPhone.")
                            .font(.footnote).multilineTextAlignment(.center)
                    }.padding(.vertical)
                }
                Button { store.refresh(force: true) } label: {
                    Label(store.refreshing ? "Updating…" : "Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(store.refreshing)
                .tint(violet)
            }
            .padding(.horizontal, 2)
        }
        .navigationTitle("Usage")
        .privacySensitive()
    }
}

private struct WatchPlanCard: View {
    let plan: UsageSnapshot.Plan
    let now: Date
    private var tint: Color {
        switch plan.id {
        case .pro: Color(red: 1, green: 0.81, blue: 0.37)
        case .claude: Color(red: 1, green: 0.63, blue: 0.45)
        case .plus: violet
        }
    }

    private var provider: some View {
        HStack(spacing: 4) {
            Image(plan.id == .claude ? "Claude" : "ChatGPT")
                .resizable().scaledToFit().frame(width: 16, height: 16)
                .frame(width: 23, height: 23)
                .background(.white.opacity(0.065), in: .rect(cornerRadius: 8))
                .accessibilityHidden(true)
            Text(plan.id.name).font(.system(.footnote, design: .rounded, weight: .bold))
        }
    }

    private var badge: some View {
        Text(plan.badge)
            .font(.system(.caption, design: .rounded, weight: .bold))
            .foregroundStyle(.white).tracking(0.25)
            .shadow(color: .black, radius: 1, y: 1)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background {
                Capsule().fill(tint.opacity(0.22)).blur(radius: 5)
                WatchSurface(name: "badge-" + plan.id.rawValue, tint: tint)
            }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) { provider.fixedSize(); Spacer(minLength: 0); badge.fixedSize() }
                VStack(alignment: .leading, spacing: 4) { provider; badge }
            }
            .accessibilityElement(children: .combine)
            ForEach(Array(plan.windows.enumerated()), id: \.offset) { _, window in
                WatchMeter(window: window, provider: plan.id, tint: tint, now: now)
            }
            if plan.windows.isEmpty {
                Text("No limits reported").font(.caption).foregroundStyle(.secondary)
            }
            if let credits = plan.credits {
                Divider()
                Text("Usage credits").font(.caption2).foregroundStyle(.secondary)
                Text(credits.status).font(.caption.weight(.semibold))
                if let spent = credits.spent {
                    let amount = spent.formatted(.currency(code: credits.currency))
                    if let cap = credits.limit {
                        Text("\(amount) of \(cap.formatted(.currency(code: credits.currency)))").font(.caption2)
                    } else {
                        Text("\(amount) spent").font(.caption2)
                    }
                }
            }
            if let retry = plan.retry, retry > now {
                Text("Refresh after \(retry, style: .time)").font(.caption2).foregroundStyle(.orange)
            } else if plan.failed {
                Text("Check account on iPhone").font(.caption2).foregroundStyle(.orange)
            }
            HStack {
                if let checked = plan.checked {
                    Label(checked.formatted(date: Calendar.current.isDate(checked, inSameDayAs: now) ? .omitted : .abbreviated,
                                            time: .shortened), systemImage: "clock")
                        .accessibilityLabel("Last checked \(checked.formatted(date: .abbreviated, time: .shortened))")
                }
                Spacer(minLength: 2)
                if let price = plan.price { Text("$\(price)/mo") }
            }.font(.caption2).foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 19, style: .continuous)
            shape.fill(WispTheme.card)
                .overlay(shape.fill(LinearGradient(colors: [tint.opacity(0.11), .clear], startPoint: .topLeading, endPoint: .center)))
                .overlay(shape.strokeBorder(.white.opacity(0.1)))
        }
    }
}

private struct WatchMeter: View {
    let window: UsageSnapshot.Window
    let provider: UsageSnapshot.Provider
    let tint: Color
    let now: Date
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        let left = window.remaining
        let expired = window.expired(at: now)
        let style = AllowanceStyle(remaining: left, tint: tint)
        let name = left == 0 ? "empty" : style.heat == 1 ? "critical" : style.heat > 0 ? "low" : provider.rawValue
        let percentage = left > 0 && left < 0.1 ? "<0.1" : left.formatted(.number.precision(.fractionLength(0...1)))
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(window.name)
                Spacer(minLength: 0)
                Text(expired ? "Outdated" : left == 0 ? "Limit hit" : "\(percentage)% left")
                    .fontWeight(.semibold).foregroundStyle(expired ? Color.secondary : style.tint).monospacedDigit()
            }.font(.caption)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.13))
                    if !expired {
                        WatchSurface(name: "bar-" + name, tint: style.tint, offset: window.seconds / 3600)
                            .frame(width: proxy.size.width * (left == 0 ? 1 : style.fraction))
                            .scaleEffect(x: direction == .rightToLeft ? -1 : 1)
                    }
                }
            }.frame(height: 7).accessibilityHidden(true)
            if expired {
                Text("Refresh for new limits").font(.caption2).foregroundStyle(.secondary)
            } else if let date = window.reset {
                Text("Resets \(date.formatted(.dateTime.month(.abbreviated).day().hour().minute()))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }.accessibilityElement(children: .combine)
    }
}

private struct Costs: View {
    let snapshot: UsageSnapshot
    let now: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let total = snapshot.totalPrice {
                LabeledContent("Plans", value: "$\(total)/mo")
                Text("US list prices before tax").font(.caption2).foregroundStyle(.secondary)
                Divider()
            }
            Text("Estimated API cost").font(.headline)
            let day = Calendar.current.isDate(snapshot.sent, inSameDayAs: now) ? "Today" : snapshot.sent.formatted(.dateTime.month().day())
            LabeledContent(day, value: usd(snapshot.today))
            LabeledContent("30 days", value: usd(snapshot.month))
            if snapshot.unpriced > 0 {
                Text("\(snapshot.unpriced) unpriced requests excluded.").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .font(.footnote).monospacedDigit().padding(8)
    }

    private func usd(_ amount: Double?) -> String {
        guard let amount else { return "—" }
        if amount > 0 && amount < 0.001 { return "<$0.001" }
        return amount.formatted(.currency(code: "USD").precision(.fractionLength(amount > 0 && amount < 1 ? 3 : 2)))
    }
}
