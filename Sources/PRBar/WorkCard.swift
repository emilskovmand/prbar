import SwiftUI

/// An agent as the work it's doing: its latest screenshot, or its last words when it has none.
struct WorkCard: View {
    let linked: Store.LinkedAgent
    let summary: T3Work.Summary
    let startedByCEO: Bool
    let view: () -> Void
    @State private var hovered = false

    private var agent: Agent { linked.agent }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button(action: view) {
                preview
                    .frame(maxWidth: .infinity)
                    .frame(height: 190)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(border, lineWidth: hovered ? 1.5 : 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .help("View the work")
            .accessibilityLabel("View the work of \(agent.name)")

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle().fill(Indicator(agent.state).color).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text(agent.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                }
                AgentFacts(linked: linked, startedByCEO: startedByCEO)
                AgentRequest(summary: summary).padding(.top, 2)
            }
            .padding(.horizontal, 2)
        }
        .help(agent.name)
    }

    private var border: Color {
        if hovered { return .accentColor }
        return agent.state == .needsYou ? Indicator.needsYou.color.opacity(0.7) : Color.primary.opacity(0.1)
    }

    @ViewBuilder private var preview: some View {
        if let shot = summary.shots.first {
            ShotImage(shot: shot, pixels: 800)
                .padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottomTrailing) {
                    Text("\(relativeTime(shot.at)) ago")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.regularMaterial, in: Capsule())
                        .padding(7)
                }
        } else {
            Text(summary.latest.map(markdown) ?? "")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// "#418 · Working · 2 subagents", and the PR's problems.
private struct AgentFacts: View {
    let linked: Store.LinkedAgent
    var startedByCEO = false

    var body: some View {
        HStack(spacing: 7) {
            Text(facts.joined(separator: " · ")).foregroundStyle(.secondary)
            ForEach(linked.pr.map(problemTags) ?? [], id: \.self) { TagLabel(tag: $0) }
        }
        .font(.system(size: 11))
        .lineLimit(1)
    }

    private var facts: [String] {
        let agent = linked.agent
        let state = switch agent.state {
        case .needsYou: "Needs you"
        case .working: "Working"
        case .watching: "Watching"
        case .idle: "Idle \(relativeTime(agent.lastActivity))"
        }
        let subagents = agent.runningSubagents
        return [linked.pr.map { "#\($0.number)" }, state,
                subagents > 0 ? "\(subagents) subagent\(subagents == 1 ? "" : "s")" : nil,
                startedByCEO ? "Started by the CEO" : nil].compactMap { $0 }
    }
}

/// What an agent is waiting for you to say. You answer through the CEO, or give a permission in T3 Code.
private struct AgentRequest: View {
    let summary: T3Work.Summary

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if summary.needsPermission {
                Text("Wants your permission, which you give in T3 Code")
            }
            ForEach(Array(summary.questions.enumerated()), id: \.offset) { _, question in
                Text(markdown(question.text))
                ForEach(question.options, id: \.self) { Text("• \($0)").foregroundStyle(.secondary) }
            }
        }
        .font(.system(size: 12))
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One agent's recent screenshots, large, with its last words.
struct WorkViewer: View {
    let linked: Store.LinkedAgent
    let summary: T3Work.Summary
    let close: () -> Void
    /// The screenshot picked from the strip; the newest until then, also when a newer one comes in.
    @State private var picked: String?

    private var shot: T3Work.Shot? { summary.shots.first { $0.id == picked } ?? summary.shots.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(linked.agent.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    AgentFacts(linked: linked)
                }
                Spacer()
                Button("Open Chat") { ChatOpener.open(linked.agent) }.help(ChatOpener.destination(for: linked.agent))
                Button("Close", action: close).keyboardShortcut(.cancelAction)
            }
            AgentRequest(summary: summary)
            if let shot {
                ShotImage(shot: shot, pixels: 2400).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let latest = summary.latest {
                ScrollView {
                    Text(markdown(latest))
                        .font(.system(size: 12.5))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: shot == nil ? .infinity : 84)
                .fixedSize(horizontal: false, vertical: shot != nil)
            }
            if summary.shots.count > 1 { strip }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(summary.shots) { candidate in
                    let selected = candidate.id == shot?.id
                    Button { picked = candidate.id } label: {
                        ShotImage(shot: candidate, pixels: 240)
                            .frame(width: 96, height: 64)
                            .background(Color.primary.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: selected ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                    .help("\(relativeTime(candidate.at)) ago")
                    .accessibilityLabel("Screenshot from \(relativeTime(candidate.at)) ago")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }
}

/// A screenshot fitted into the space it gets.
private struct ShotImage: View {
    let shot: T3Work.Shot
    let pixels: Int
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image = image ?? ShotImages.cached(shot, pixels: pixels) {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else if failed {
                Image(systemName: "photo").foregroundStyle(.tertiary)
            } else {
                Color.clear
            }
        }
        // The last picture stays until the next one is ready, so the card doesn't blink.
        .task(id: shot.id) {
            let loaded = await ShotImages.load(shot, pixels: pixels)
            guard !Task.isCancelled else { return }
            image = loaded
            failed = loaded == nil
        }
    }
}
