import ActivityKit
import SwiftUI
import WidgetKit

@main
struct KeystoneWidgets: WidgetBundle {
    var body: some Widget { ReplyLiveActivity() }
}

private let accent = Color(red: 0.26, green: 0.52, blue: 1.0)

struct WispMark: View {
    var size: CGFloat = 22
    var active = false
    var body: some View {
        ZStack {
            Path { p in
                p.move(to: CGPoint(x: 0, y: size * 0.67))
                p.addCurve(to: CGPoint(x: size * 0.58, y: size * 0.04),
                           control1: CGPoint(x: size * 0.32, y: size * 0.72),
                           control2: CGPoint(x: size * 0.1, y: size * 0.04))
                p.addCurve(to: CGPoint(x: 0, y: size * 0.67),
                           control1: CGPoint(x: size * 1.34, y: size * 0.04),
                           control2: CGPoint(x: size * 0.99, y: size * 1.55))
            }.fill(.linearGradient(colors: [.white, active ? .indigo : .gray], startPoint: .center, endPoint: .bottom))
            HStack(spacing: size * 0.14) {
                Capsule().fill(.black)
                Capsule().fill(.black)
            }.frame(width: size * 0.32, height: size * 0.21).offset(x: size * 0.14, y: -size * 0.08)
        }.frame(width: size, height: size)
    }
}

struct ReplyLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReplyAttributes.self) { ctx in
            LockScreenReply(attrs: ctx.attributes, state: ctx.state)
                .activityBackgroundTint(Color(red: 0.055, green: 0.055, blue: 0.065).opacity(0.94))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            let s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        WispMark(size: 24, active: s.phase.isActive)
                        Text("Wisp").font(.system(size: 15, weight: .semibold))
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Elapsed(state: s).font(.system(size: 15, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(ctx.attributes.question).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                        StatusLine(state: s)
                        if !s.preview.isEmpty {
                            Text(s.preview).font(.system(size: 14)).foregroundStyle(.white.opacity(0.62)).lineLimit(2)
                                .contentTransition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4).padding(.top, 4)
                }
            } compactLeading: {
                WispMark(size: 18, active: s.phase.isActive)
            } compactTrailing: {
                Group {
                    if s.phase.isActive {
                        Image(systemName: s.phase.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(accent)
                            .contentTransition(.symbolEffect(.replace))
                    } else {
                        Image(systemName: s.phase.symbol).font(.system(size: 13, weight: .bold))
                            .foregroundStyle(s.phase == .done ? Color.green : Color.orange)
                    }
                }
            } minimal: {
                WispMark(size: 16, active: s.phase.isActive)
            }
            .keylineTint(accent)
        }
    }
}

struct LockScreenReply: View {
    let attrs: ReplyAttributes
    let state: ReplyAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                WispMark(size: 22, active: state.phase.isActive)
                Text("Wisp").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                Spacer(minLength: 0)
                Elapsed(state: state).font(.system(size: 14, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(0.5))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(attrs.question)
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).lineLimit(2)
                StatusLine(state: state)
            }
            if !state.preview.isEmpty {
                Text(state.preview)
                    .font(.system(size: 15)).foregroundStyle(.white.opacity(0.62)).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentTransition(.opacity)
            }
            PhaseBar(phase: state.phase)
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
    }
}

struct StatusLine: View {
    let state: ReplyAttributes.ContentState
    var color: Color {
        switch state.phase { case .done: .green; case .paused: .orange; case .failed: .red; default: accent }
    }
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: state.phase.symbol).font(.system(size: 12, weight: .bold)).foregroundStyle(color)
                .contentTransition(.symbolEffect(.replace))
            Text(state.status).font(.system(size: 14, weight: .medium)).foregroundStyle(color)
                .contentTransition(.opacity)
        }
    }
}

/// Three-step progress: think → write → done, with the current step filled.
struct PhaseBar: View {
    let phase: ReplyAttributes.Phase
    var step: Int {
        switch phase {
        case .thinking, .searching, .calculating: 1
        case .writing, .building: 2
        case .done: 3
        case .paused, .failed: 2
        }
    }
    var body: some View {
        HStack(spacing: 5) {
            ForEach(1...3, id: \.self) { i in
                Capsule()
                    .fill(i <= step ? (phase == .done ? Color.green : phase == .paused ? .orange : accent) : Color.white.opacity(0.14))
                    .frame(height: 4)
            }
        }
    }
}

struct Elapsed: View {
    let state: ReplyAttributes.ContentState
    var body: some View {
        if let end = state.endedAt {
            Text(Duration.seconds(end.timeIntervalSince(state.startedAt)).formatted(.time(pattern: .minuteSecond)))
        } else {
            Text(timerInterval: state.startedAt...Date.distantFuture, countsDown: false)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 52)
        }
    }
}
