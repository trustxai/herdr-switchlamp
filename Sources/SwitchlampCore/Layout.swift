import Foundation

/// What the window draws, decided without AppKit so it can be tested: one `Entry` per agent row,
/// one per machine that is down, the counts for the header, and a footer when something is not
/// current. Every agent is here; the view shows a window of them and scrolls.
public struct Layout: Equatable {
    public enum Entry: Equatable {
        case agent(AgentLine)
        /// A saved machine that never answered in this run.
        case offline(machine: String)

        public var id: String? {
            if case .agent(let a) = self { return a.id }
            return nil
        }
    }

    public struct AgentLine: Equatable {
        public let id: String
        public let status: Row.Status
        public let machine: String
        public let workspace: String
        public let tab: String
        public let tabNamed: Bool
        /// The agent kind ("claude", "codex"…).
        public let agent: String
        /// The pane's name or its agent's title; in a split tab its number goes first ("2 · …").
        public let pane: String

        /// The compact mode's second line: the agent, then the pane when it has a name.
        public var detail: String {
            pane.isEmpty ? agent : (agent.isEmpty ? pane : "\(agent) · \(pane)")
        }

        /// The table mode's last column: the pane, and the agent kind only when it is not
        /// claude, as Switchboard's popup shows it.
        public var paneColumn: String {
            let kind = (agent.isEmpty || agent == "claude") ? "" : agent
            return [kind, pane].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    public let entries: [Entry]
    public let agents: Int
    public let blocked: Int
    public let done: Int
    public let working: Int
    /// "waiting for new-vm · gpu 40 s old", or nil when every machine is current.
    public let footer: String?
    /// A problem to show instead of rows (Switchboard missing, the stream failed).
    public let message: String?
    /// False while the rows on screen are the last ones before the stream stopped (they are
    /// drawn dimmed and the footer says why), or before any document when there is a problem.
    public let live: Bool

    /// Blocked plus done: what the badge counts.
    public var attention: Int { blocked + done }

    /// "66 agents · 8 done · 1 working": the header's summary, zero counts left out.
    public var summary: String {
        var parts = ["\(agents) agent" + (agents == 1 ? "" : "s")]
        if blocked > 0 { parts.append("\(blocked) blocked") }
        if done > 0 { parts.append("\(done) done") }
        if working > 0 { parts.append("\(working) working") }
        return parts.joined(separator: " · ")
    }

    /// "72 · 3 done · 3 working": the summary for a narrow header.
    public var shortSummary: String {
        var parts = ["\(agents)"]
        if blocked > 0 { parts.append("\(blocked) blocked") }
        if done > 0 { parts.append("\(done) done") }
        if working > 0 { parts.append("\(working) working") }
        return parts.joined(separator: " · ")
    }

    /// stale: the stream stopped after `doc` arrived (the problem, shown until the next one).
    public static func make(_ doc: RowsDocument?, message: String? = nil, stale: String? = nil) -> Layout {
        guard let doc = doc else {
            return Layout(entries: [], agents: 0, blocked: 0, done: 0, working: 0, footer: nil,
                          message: message ?? stale ?? "waiting for Switchboard…",
                          live: message == nil && stale == nil)
        }
        let agents = doc.rows.filter { $0.kind == .agent }
        let lines = agents.map { r in
            Entry.agent(AgentLine(id: r.id, status: r.status, machine: r.machine, workspace: r.workspace,
                                  tab: r.tab, tabNamed: r.tabNamed, agent: r.agent, pane: r.pane))
        }
        let offline = doc.machines.filter { $0.state == .down }.map { Entry.offline(machine: $0.label) }
        var notes: [String] = []
        let pending = doc.machines.filter { $0.state == .pending }.map(\.label)
        if !pending.isEmpty { notes.append("waiting for " + pending.joined(separator: ", ")) }
        for m in doc.machines where m.state == .stale {
            notes.append("\(m.label) \(m.age ?? "") old".replacingOccurrences(of: "  ", with: " "))
        }
        if let stale = stale { notes.insert("not live: " + stale, at: 0) }
        let msg = message ?? doc.error.map { "switchboard: \($0)" }
        func count(_ s: Row.Status) -> Int { agents.filter { $0.status == s }.count }
        return Layout(entries: lines + offline, agents: agents.count, blocked: count(.blocked),
                      done: count(.done), working: count(.working),
                      footer: notes.isEmpty ? nil : notes.joined(separator: " · "),
                      message: (agents.isEmpty && offline.isEmpty) ? (msg ?? "no agents") : msg,
                      live: stale == nil)
    }
}

/// Fits text into a column count the way a terminal does: cut at the end with `…`.
public func truncate(_ text: String, to width: Int) -> String {
    guard width > 0 else { return "" }
    if text.count <= width { return text }
    if width == 1 { return "…" }
    return String(text.prefix(width - 1)) + "…"
}

/// `truncate`, then padded with spaces to exactly `width` columns.
public func cell(_ text: String, _ width: Int) -> String {
    let t = truncate(text, to: width)
    return t + String(repeating: " ", count: max(0, width - t.count))
}

/// The first entry a window of `visible` entries can start at, kept inside bounds.
public func clampOffset(_ offset: Int, count: Int, visible: Int) -> Int {
    max(0, min(offset, count - visible))
}
