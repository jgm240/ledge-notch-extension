import SwiftUI

/// Two half-circles turning in opposite directions; they speed up while the assistant is working.
private struct Orb: View {
    let busy: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !busy)) { context in
            let turn = context.date.timeIntervalSinceReferenceDate
            ZStack {
                Circle().fill(RadialGradient(colors: [Theme.violet.opacity(busy ? 0.55 : 0.3), .clear],
                                             center: .center, startRadius: 0, endRadius: 46))
                arc(Theme.pink, 62).rotationEffect(.degrees(busy ? turn * 220 : -30))
                arc(Theme.cyan, 36).rotationEffect(.degrees(busy ? -turn * 320 : 150))
            }
        }
        .frame(width: 92, height: 92)
    }

    private func arc(_ color: Color, _ size: CGFloat) -> some View {
        Circle().trim(from: 0, to: 0.5)
            .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
            .frame(width: size, height: size)
    }
}

struct AssistantView: View {
    @ObservedObject var assistant: OpenVAClient
    @Binding var isTyping: Bool
    @State private var draft = ""
    @FocusState private var focused: Bool
    @Environment(\.cornerScale) private var cornerScale

    private let suggestions = ["What time is it?", "Set a timer for 5 minutes", "What's playing?"]

    var body: some View {
        HStack(spacing: 16) {
            VStack(spacing: 4) {
                Orb(busy: assistant.busy)
                Text(status).font(Theme.font(10, .semibold)).foregroundStyle(Theme.secondary)
            }
            if assistant.connected { conversation } else { offline }
        }
        .onChange(of: focused) { _, value in isTyping = value }
        .onDisappear { isTyping = false }
    }

    private var offline: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("OpenVA is asleep").font(Theme.font(15, .bold))
            Text("Start it to ask questions, set timers and control your Mac from here.")
                .font(Theme.font(11)).foregroundStyle(Theme.secondary)
            Button("Start OpenVA", action: assistant.launch).buttonStyle(ChipButtonStyle(tint: Theme.cyan))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var conversation: some View {
        VStack(spacing: 8) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 6) {
                    if assistant.question.isEmpty && assistant.answer.isEmpty {
                        Text("How can I help?").font(Theme.font(15, .bold))
                        HStack(spacing: 6) {
                            ForEach(suggestions, id: \.self) { text in
                                Button(text) { assistant.ask(text) }.buttonStyle(ChipButtonStyle())
                            }
                        }
                    }
                    if !assistant.question.isEmpty {
                        Text(assistant.question).font(Theme.font(11, .medium))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Rounded(radius: 11, scale: cornerScale).fill(Theme.violet.opacity(0.4)))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    if !assistant.answer.isEmpty {
                        Text(assistant.answer).font(Theme.font(12)).textSelection(.enabled)
                    } else if assistant.busy {
                        Text("…").font(Theme.font(16, .bold)).foregroundStyle(Theme.cyan)
                    }
                    if assistant.needsApproval {
                        Label("Approve or deny in OpenVA's own window", systemImage: "exclamationmark.shield.fill")
                            .font(Theme.font(11, .semibold)).foregroundStyle(.orange)
                    }
                    ForEach(assistant.timers, id: \.id) { timer in
                        HStack(spacing: 5) {
                            Image(systemName: "timer")
                            Text(timer.label.isEmpty ? "Timer" : timer.label)
                            Text(timer.end, style: .timer).monospacedDigit()
                        }
                        .font(Theme.font(11, .semibold)).foregroundStyle(.orange)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            inputBar
        }
    }

    private var inputBar: some View {
        HStack(spacing: 6) {
            TextField("Type to OpenVA…", text: $draft)
                .textFieldStyle(.plain).font(Theme.font(12))
                .focused($focused)
                .onSubmit(submit)
                .padding(.horizontal, 13).frame(height: 30)
                .background(Capsule().fill(Theme.card))
                .overlay(Capsule().strokeBorder(focused ? Theme.cyan.opacity(0.7) : Theme.stroke))
            if assistant.busy {
                Button(action: assistant.stop) { Image(systemName: "stop.fill") }
                    .buttonStyle(GlowButtonStyle(filled: true)).help("Stop")
            } else if draft.isEmpty {
                Button(action: assistant.listen) { Image(systemName: "mic.fill") }
                    .buttonStyle(GlowButtonStyle(filled: true)).help("Speak")
            } else {
                Button(action: submit) { Image(systemName: "arrow.up").fontWeight(.bold) }
                    .buttonStyle(GlowButtonStyle(filled: true)).help("Send")
            }
            Button(action: assistant.showWindow) { Image(systemName: "macwindow") }
                .buttonStyle(GlowButtonStyle()).help("Open OpenVA")
        }
    }

    private func submit() {
        assistant.ask(draft)
        draft = ""
    }

    private var status: String {
        guard assistant.connected else { return "Offline" }
        switch assistant.activity {
        case .idle: return "Ready"
        case .loading: return "Loading…"
        case .listening: return "Listening…"
        case .thinking: return "Thinking…"
        case .speaking: return "Speaking…"
        }
    }
}
