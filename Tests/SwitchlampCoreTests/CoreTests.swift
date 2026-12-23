import XCTest
@testable import SwitchlampCore

final class DocumentTests: XCTestCase {
    func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    func testDecodesTheContract() throws {
        let doc = try RowsDocument.parse(line: fixture("rows-basic"))
        XCTAssertEqual(doc.machines.map(\.state), [.ok, .ok, .stale, .pending, .down])
        XCTAssertEqual(doc.rows.count, 5)
        let first = doc.rows[0]
        XCTAssertEqual(first.status, .blocked)
        XCTAssertEqual(first.machineID, "m_build")
        XCTAssertEqual(first.tabNamed, true)
        XCTAssertEqual(doc.rows[2].tabNamed, false)
        XCTAssertEqual(doc.rows[4].kind, .terminal)
    }

    func testRefusesAnotherMajorVersion() throws {
        XCTAssertThrowsError(try RowsDocument.parse(line: fixture("rows-v2"))) { error in
            XCTAssertEqual(error as? DocumentError, .unsupportedSchema("switchboard-rows/2"))
        }
    }

    func testAnotherMajorVersionWithAnotherShapeSaysSo() throws {
        // A /2 whose rows are not an array must still be reported as a newer schema.
        XCTAssertThrowsError(try RowsDocument.parse(line: fixture("rows-v2-shape"))) { error in
            XCTAssertEqual(error as? DocumentError, .unsupportedSchema("switchboard-rows/2"))
        }
    }

    func testRefusesALineThatIsNotADocument() {
        XCTAssertThrowsError(try RowsDocument.parse(line: Data("not json".utf8))) { error in
            XCTAssertEqual(error as? DocumentError, .notJSON)
        }
        XCTAssertThrowsError(try RowsDocument.parse(line: Data("{\"rows\": []}".utf8)))
    }

    func testOddEntriesAreDroppedNotTheDocument() throws {
        let doc = try RowsDocument.parse(line: fixture("rows-odd"))
        // The machine with an unknown state reads as pending; the one without an id is dropped.
        XCTAssertEqual(doc.machines.map(\.state), [.pending])
        // The row with an unknown status reads as unknown; rows missing an id or with an
        // unknown kind are dropped.
        XCTAssertEqual(doc.rows.map(\.id), ["x"])
        XCTAssertEqual(doc.rows[0].status, .unknown)
    }
}

final class LayoutTests: XCTestCase {
    func doc() throws -> RowsDocument {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "rows-basic", withExtension: "json", subdirectory: "Fixtures"))
        return try RowsDocument.parse(line: Data(contentsOf: url))
    }

    func testKeepsSwitchboardOrderAndHidesTerminals() throws {
        let layout = Layout.make(try doc())
        let ids = layout.entries.compactMap { e -> String? in
            if case .agent(let a) = e { return a.id }
            return nil
        }
        XCTAssertEqual(ids, ["m_build|a|w1:p1|w1:t1", "|a|w2:p1|w2:t1", "m_build|a|w3:p2|w3:t1", "m_gpu|a|w1:p1|w1:t2"])
    }

    func testDownMachinesGetOneRowEachAfterTheAgents() throws {
        let layout = Layout.make(try doc())
        XCTAssertEqual(layout.entries.last, .offline(machine: "old-vm"))
        XCTAssertEqual(layout.entries.filter { if case .offline = $0 { return true }; return false }.count, 1)
    }

    func testAttentionCountsBlockedAndDone() throws {
        XCTAssertEqual(Layout.make(try doc()).attention, 2)
    }

    func testFooterNamesPendingAndStaleMachines() throws {
        XCTAssertEqual(Layout.make(try doc()).footer, "waiting for new-vm · gpu 40 s old")
    }

    func testDetailLine() throws {
        let agents = Layout.make(try doc()).entries.compactMap { e -> Layout.AgentLine? in
            if case .agent(let a) = e { return a }
            return nil
        }
        XCTAssertEqual(agents.map(\.detail), ["claude", "codex", "claude · 2 · reviewer", ""])
    }

    func testEveryAgentIsKeptAndCounted() throws {
        let layout = Layout.make(try doc())
        XCTAssertEqual(layout.entries.count, 5)  // 4 agents + the offline machine; the view scrolls
        XCTAssertEqual(layout.summary, "4 agents · 1 blocked · 1 done · 1 working")
        XCTAssertEqual(layout.shortSummary, "4 · 1 blocked · 1 done · 1 working")
    }

    func testTablePaneColumnShowsTheKindOnlyWhenNotClaude() throws {
        let agents = Layout.make(try doc()).entries.compactMap { e -> Layout.AgentLine? in
            if case .agent(let a) = e { return a }
            return nil
        }
        XCTAssertEqual(agents.map(\.paneColumn), ["", "codex", "2 · reviewer", ""])
    }

    func testScrollOffsetStaysInBounds() {
        XCTAssertEqual(clampOffset(-3, count: 66, visible: 12), 0)
        XCTAssertEqual(clampOffset(60, count: 66, visible: 12), 54)
        XCTAssertEqual(clampOffset(5, count: 4, visible: 12), 0)
        XCTAssertEqual(cell("Release notes", 8), "Release…")
        XCTAssertEqual(cell("vm42", 6), "vm42  ")
    }

    func testNoDocumentShowsAMessage() {
        XCTAssertEqual(Layout.make(nil).message, "waiting for Switchboard…")
        XCTAssertTrue(Layout.make(nil).live)  // starting up is not a problem
        let missing = Layout.make(nil, message: "switchboard not found")
        XCTAssertEqual(missing.message, "switchboard not found")
        XCTAssertFalse(missing.live)  // a problem before the first document is not live either
    }

    func testStaleRowsStayDimmedWithTheProblem() throws {
        let layout = Layout.make(try doc(), stale: "switchboard exited (1)")
        XCTAssertFalse(layout.live)
        XCTAssertEqual(layout.entries.count, 5)  // the last rows are kept
        XCTAssertEqual(layout.footer, "not live: switchboard exited (1) · waiting for new-vm · gpu 40 s old")
        XCTAssertTrue(Layout.make(try doc()).live)
    }

    func testErrorDocumentShowsTheError() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "rows-error", withExtension: "json", subdirectory: "Fixtures"))
        let layout = Layout.make(try RowsDocument.parse(line: Data(contentsOf: url)))
        XCTAssertEqual(layout.message, "switchboard: the local herdr did not answer")
        XCTAssertTrue(layout.entries.isEmpty)
    }

    func testTruncate() {
        XCTAssertEqual(truncate("Herdr Plugins", to: 20), "Herdr Plugins")
        XCTAssertEqual(truncate("Release notes", to: 8), "Release…")
        XCTAssertEqual(truncate("abc", to: 1), "…")
        XCTAssertEqual(truncate("abc", to: 0), "")
    }
}

final class StreamTests: XCTestCase {
    func testSplitsLinesAcrossChunks() {
        var buf = LineBuffer()
        XCTAssertEqual(buf.append(Data("{\"a\":".utf8)), [])
        XCTAssertEqual(buf.append(Data("1}\n{\"b\":2}\n{\"c\"".utf8)).map { String(decoding: $0, as: UTF8.self) },
                       ["{\"a\":1}", "{\"b\":2}"])
        XCTAssertEqual(buf.append(Data(":3}\n".utf8)).map { String(decoding: $0, as: UTF8.self) }, ["{\"c\":3}"])
    }

    func testManyLinesInOneChunk() {
        var buf = LineBuffer()
        let chunk = Data((0..<500).map { "{\"n\":\($0)}\n" }.joined().utf8)
        XCTAssertEqual(buf.append(chunk).count, 500)
    }

    func testSkipsEmptyLines() {
        var buf = LineBuffer()
        XCTAssertEqual(buf.append(Data("\n\n{}\n".utf8)).count, 1)
    }

    func testDropsALineTooLongAndRecovers() {
        var buf = LineBuffer(maxLine: 8)
        XCTAssertEqual(buf.append(Data("0123456789".utf8)), [])       // over the cap, no newline yet
        XCTAssertEqual(buf.append(Data("abcdef".utf8)), [])           // still the same line
        let out = buf.append(Data("xyz\nok\n".utf8)).map { String(decoding: $0, as: UTF8.self) }
        XCTAssertEqual(out, ["ok"])                                   // its tail is not a line
    }

    func testSupervisorDetectsSilenceAndBacksOff() {
        var s = Supervisor(timeout: 90, delays: [1, 5], healthyAfter: 60)
        let t0 = Date(timeIntervalSince1970: 0)
        s.started(at: t0)
        XCTAssertFalse(s.isSilent(at: t0.addingTimeInterval(60)))
        XCTAssertTrue(s.isSilent(at: t0.addingTimeInterval(91)))
        XCTAssertEqual(s.exited(), 1)
        XCTAssertEqual(s.exited(), 5)
        XCTAssertEqual(s.exited(), 5)
        // One line and a crash is not healthy: the delay keeps growing.
        s.started(at: t0)
        s.gotLine(at: t0.addingTimeInterval(1))
        XCTAssertEqual(s.exited(), 5)
        // A run that stayed alive past healthyAfter resets it.
        s.started(at: t0)
        s.gotLine(at: t0.addingTimeInterval(61))
        XCTAssertEqual(s.exited(), 1)
    }

    func testWakingRestartsTheSilenceClock() {
        var s = Supervisor(timeout: 90)
        let t0 = Date(timeIntervalSince1970: 0)
        s.started(at: t0)
        let wake = t0.addingTimeInterval(3600)
        XCTAssertTrue(s.isSilent(at: wake))      // an hour asleep looks like silence
        s.started(at: wake)                       // what didWake() does
        XCTAssertFalse(s.isSilent(at: wake.addingTimeInterval(30)))
    }
}

final class ANSITests: XCTestCase {
    func testPlainTextIsOneRun() {
        XCTAssertEqual(ANSI.parse("hello\nworld"), [ANSI.Run(text: "hello\nworld", style: ANSI.Style())])
    }

    func testBasicColorsBoldAndReset() {
        let runs = ANSI.parse("\u{1B}[1;31mred\u{1B}[0m plain \u{1B}[92mbright")
        XCTAssertEqual(runs.map(\.text), ["red", " plain ", "bright"])
        XCTAssertEqual(runs[0].style.fg, .palette(1))
        XCTAssertTrue(runs[0].style.bold)
        XCTAssertEqual(runs[1].style, ANSI.Style())
        XCTAssertEqual(runs[2].style.fg, .palette(10))
    }

    func testExtendedColorsInBothForms() {
        let runs = ANSI.parse("\u{1B}[38;5;208ma\u{1B}[38;2;1;2;3mb\u{1B}[38:2::4:5:6mc\u{1B}[48;5;17md")
        XCTAssertEqual(runs[0].style.fg, .palette(208))
        XCTAssertEqual(runs[1].style.fg, .rgb(1, 2, 3))
        XCTAssertEqual(runs[2].style.fg, .rgb(4, 5, 6))
        XCTAssertEqual(runs[3].style.bg, .palette(17))
    }

    func testDimAndItalicAndTheirResets() {
        let runs = ANSI.parse("\u{1B}[2;3mx\u{1B}[22;23my")
        XCTAssertTrue(runs[0].style.dim && runs[0].style.italic)
        XCTAssertFalse(runs[1].style.dim || runs[1].style.italic)
    }

    func testOtherSequencesAndControlCharactersAreDropped() {
        // A cursor move and a BEL must not show up as text.
        XCTAssertEqual(ANSI.parse("a\u{1B}[2Kb\u{07}c").map(\.text).joined(), "abc")
    }

    func testXtermCube() {
        XCTAssertTrue(ANSI.xterm(16) == (0, 0, 0))
        XCTAssertTrue(ANSI.xterm(231) == (255, 255, 255))
        XCTAssertTrue(ANSI.xterm(232) == (8, 8, 8))
    }
}

final class HotkeyTests: XCTestCase {
    func testDefaultShortcut() throws {
        let h = try XCTUnwrap(HotkeySpec.parse(HotkeySpec.defaultText))
        XCTAssertEqual(h.keyCode, 0x25)                 // kVK_ANSI_L
        XCTAssertEqual(h.modifiers, 0x1000 | 0x800 | 0x100)
        XCTAssertEqual(h.display, "⌃⌥⌘L")
    }

    func testSpellingsAndOrder() throws {
        XCTAssertEqual(HotkeySpec.parse("Cmd + Shift + Space")?.display, "⇧⌘Space")
        XCTAssertEqual(HotkeySpec.parse("option+control+k")?.display, "⌃⌥K")
        XCTAssertEqual(HotkeySpec.parse("f13")?.keyCode, 0x69)   // a function key may stand alone
        XCTAssertEqual(HotkeySpec.parse("ctrl+f5")?.display, "⌃F5")
    }

    func testRejectsWhatIsNotAShortcut() {
        XCTAssertNil(HotkeySpec.parse("l"))              // a bare letter would eat typing
        XCTAssertNil(HotkeySpec.parse("f"))              // the letter f is not a function key
        XCTAssertNil(HotkeySpec.parse("ctrl+alt"))       // no key
        XCTAssertNil(HotkeySpec.parse("ctrl+a+b"))       // two keys
        XCTAssertNil(HotkeySpec.parse("hyper+l"))        // unknown name
        XCTAssertNil(HotkeySpec.parse("ctrl++l"))
        XCTAssertNil(HotkeySpec.parse(""))
    }
}

final class VersionTests: XCTestCase {
    func testParse() {
        XCTAssertEqual(SwitchboardVersion.parse("switchboard 0.3.0\n"), [0, 3, 0])
        XCTAssertEqual(SwitchboardVersion.parse("switchboard 0.4.0-rc1"), [0, 4, 0])
        XCTAssertEqual(SwitchboardVersion.parse("switchboard 1.2"), [1, 2])
        XCTAssertNil(SwitchboardVersion.parse(""))
        XCTAssertNil(SwitchboardVersion.parse("usage: switchboard ..."))
        XCTAssertNil(SwitchboardVersion.parse("switchboard x.y"))
        XCTAssertNil(SwitchboardVersion.parse("switchboard 0..3"))
    }

    func testSupported() {
        XCTAssertTrue(SwitchboardVersion.isSupported([0, 3, 0]))
        XCTAssertTrue(SwitchboardVersion.isSupported([0, 3, 1]))
        XCTAssertTrue(SwitchboardVersion.isSupported([1, 0]))
        XCTAssertFalse(SwitchboardVersion.isSupported([0, 2, 1]))
        XCTAssertFalse(SwitchboardVersion.isSupported([0, 2, 9]))
        XCTAssertFalse(SwitchboardVersion.isSupported([0]))
    }
}

final class PillTests: XCTestCase {
    func line(_ id: String, _ status: Row.Status) -> Layout.Entry {
        .agent(Layout.AgentLine(id: id, status: status, machine: "laptop", workspace: "w", tab: "t",
                                tabNamed: true, agent: "claude", pane: ""))
    }

    func layout(_ statuses: [Row.Status], live: Bool = true, message: String? = nil) -> Layout {
        Layout(entries: statuses.enumerated().map { line("a\($0.offset)", $0.element) }, agents: statuses.count,
               blocked: statuses.filter { $0 == .blocked }.count,
               done: statuses.filter { $0 == .done }.count,
               working: statuses.filter { $0 == .working }.count,
               footer: nil, message: message, live: live)
    }

    func layout(_ rows: [(String, Row.Status)], live: Bool = true) -> Layout {
        Layout(entries: rows.map { line($0.0, $0.1) }, agents: rows.count,
               blocked: rows.filter { $0.1 == .blocked }.count, done: rows.filter { $0.1 == .done }.count,
               working: rows.filter { $0.1 == .working }.count, footer: nil, message: nil, live: live)
    }

    func doc(_ name: String, error: String? = nil, noRows: Bool = false) throws -> RowsDocument {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        if let error = error { obj["error"] = error }
        if noRows { obj["rows"] = [] as [Any]; obj["machines"] = [] as [Any] }
        return try RowsDocument.parse(line: JSONSerialization.data(withJSONObject: obj))
    }

    func testSegmentsInOrderWithoutZeros() {
        let p = Pill.make(layout([.working, .done, .idle, .blocked, .done, .idle, .unknown]), hasDocument: true)
        XCTAssertEqual(p.segments, [Pill.Segment(status: .blocked, count: 1),
                                    Pill.Segment(status: .done, count: 2),
                                    Pill.Segment(status: .working, count: 1),
                                    Pill.Segment(status: .idle, count: 2)])
        XCTAssertNil(p.text)
        XCTAssertEqual(Pill.make(layout([.done, .unknown]), hasDocument: true).segments, [Pill.Segment(status: .done, count: 1)])
    }

    func testTextWhenNothingMoves() {
        // Idle agents are counted now; only agents of unknown state leave nothing to count.
        let idle = Pill.make(layout([.idle, .idle, .unknown]), hasDocument: true)
        XCTAssertEqual(idle.segments, [Pill.Segment(status: .idle, count: 2)])
        XCTAssertNil(idle.text)
        XCTAssertEqual(Pill.make(layout([.unknown, .unknown, .unknown]), hasDocument: true).text, "3 agents")
        XCTAssertEqual(Pill.make(layout([.unknown]), hasDocument: true).text, "1 agent")
        // Stale counts are kept, drawn dimmed.
        let stale = Pill.make(layout([.done], live: false), hasDocument: true)
        XCTAssertEqual(stale.count(.done), 1)
        XCTAssertFalse(stale.live)
    }

    /// Through Layout.make, as the app builds it: before the first document, an empty one, and
    /// one with an error and rows.
    func testThroughLayoutMake() throws {
        XCTAssertEqual(Pill.make(Layout.make(nil), hasDocument: false).text, "waiting…")
        XCTAssertTrue(Pill.make(Layout.make(nil), hasDocument: false).live)
        let missing = Pill.make(Layout.make(nil, message: "Switchboard not found"), hasDocument: false)
        XCTAssertEqual(missing.text, "offline")
        XCTAssertFalse(missing.live)
        XCTAssertEqual(Pill.make(Layout.make(try doc("rows-basic", noRows: true)), hasDocument: true).text, "no agents")
        let withError = Pill.make(Layout.make(try doc("rows-basic", error: "the local herdr did not answer")), hasDocument: true)
        XCTAssertNil(withError.text)
        XCTAssertGreaterThan(withError.count(.blocked) + withError.count(.done) + withError.count(.working), 0)
        // An error and no agents: the local herdr did not answer, not an idle fleet.
        let dead = try doc("rows-error")
        let deadPill = Pill.make(Layout.make(dead), hasDocument: true, docError: dead.error != nil)
        XCTAssertEqual(deadPill.text, "offline")
        XCTAssertFalse(deadPill.live)
    }

    func testFlash() {
        let base = layout([("a", .done), ("b", .working), ("c", .idle)])
        XCTAssertEqual(Pill.flash(from: base, to: layout([("a", .done), ("b", .done), ("c", .idle)])), .done)
        XCTAssertEqual(Pill.flash(from: base, to: layout([("a", .done), ("b", .blocked), ("c", .idle)])), .blocked)
        XCTAssertNil(Pill.flash(from: base, to: layout([("a", .working), ("b", .working), ("c", .idle)])))
        XCTAssertNil(Pill.flash(from: base, to: layout([("a", .idle), ("b", .working), ("c", .idle)])))
        // The same count, another agent: still news.
        let blockedA = layout([("a", .blocked), ("b", .working)])
        XCTAssertEqual(Pill.flash(from: blockedA, to: layout([("a", .working), ("b", .blocked)])), .blocked)
        XCTAssertNil(Pill.flash(from: blockedA, to: blockedA))
        // No earlier layout (the first document), or not live: nothing.
        XCTAssertNil(Pill.flash(from: nil, to: base))
        XCTAssertNil(Pill.flash(from: base, to: layout([("a", .done), ("b", .done)], live: false)))
        XCTAssertNil(Pill.flash(from: layout([("c", .idle)], live: false), to: base))
    }

    func testCollapseByHand() {
        // By hand: the stored choice, whatever is in front.
        for front in ["com.mitchellh.ghostty", "com.tinyspeck.slackmacgap", nil] as [String?] {
            XCTAssertTrue(Collapse.collapsed(auto: false, stored: true, frontmost: front, apps: Collapse.defaultApps, byHand: nil))
            XCTAssertFalse(Collapse.collapsed(auto: false, stored: false, frontmost: front, apps: Collapse.defaultApps, byHand: nil))
        }
        // A leftover hand choice from the automatic mode does not count.
        XCTAssertTrue(Collapse.collapsed(auto: false, stored: true, frontmost: nil, apps: [], byHand: false))
    }

    func testCollapseAutomatic() {
        let ghostty = "com.mitchellh.ghostty"
        XCTAssertTrue(Collapse.collapsed(auto: true, stored: false, frontmost: ghostty, apps: Collapse.defaultApps, byHand: nil))
        XCTAssertFalse(Collapse.collapsed(auto: true, stored: true, frontmost: "com.google.Chrome", apps: Collapse.defaultApps, byHand: nil))
        XCTAssertFalse(Collapse.collapsed(auto: true, stored: false, frontmost: ghostty, apps: Collapse.defaultApps, byHand: false))
        XCTAssertTrue(Collapse.collapsed(auto: true, stored: false, frontmost: "com.google.Chrome", apps: Collapse.defaultApps, byHand: true))
        XCTAssertFalse(Collapse.collapsed(auto: true, stored: false, frontmost: nil, apps: Collapse.defaultApps, byHand: nil))
        XCTAssertTrue(Collapse.collapsed(auto: true, stored: false, frontmost: "com.googlecode.iterm2",
                                         apps: ["com.googlecode.iterm2"], byHand: nil))
    }
}


final class PlacementTests: XCTestCase {
    // A landscape main display with the Dock at the bottom (70) and the menu bar (25), and a
    // portrait one to its right with its own menu bar, in AppKit coordinates (y up).
    let displays = [Display(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                            visible: CGRect(x: 0, y: 70, width: 1920, height: 985)),
                    Display(frame: CGRect(x: 1920, y: -840, width: 1080, height: 1920),
                            visible: CGRect(x: 1920, y: -840, width: 1080, height: 1895))]
    let lampSize = CGSize(width: 627, height: 408)

    func testDisplayOf() {
        XCTAssertEqual(Placement.display(of: CGRect(x: 100, y: 100, width: 90, height: 24), in: displays), 0)
        XCTAssertEqual(Placement.display(of: CGRect(x: 2000, y: -500, width: 90, height: 24), in: displays), 1)
        // In the Dock's strip: still the main display (its frame, not its visible frame).
        XCTAssertEqual(Placement.display(of: CGRect(x: 800, y: 20, width: 90, height: 24), in: displays), 0)
        // The center off both displays (above the main one): the one it covers most.
        XCTAssertEqual(Placement.display(of: CGRect(x: 100, y: 1060, width: 90, height: 60), in: displays), 0)
        XCTAssertNil(Placement.display(of: CGRect(x: -500, y: -500, width: 90, height: 24), in: displays))
    }

    func testLampOpensOnThePillsDisplay() {
        // The pill on the main display, the lamp's own place on the portrait one: it opens at the
        // pill, moved in from the right edge.
        let pill = CGRect(x: 1800, y: 976, width: 90, height: 24)
        let tl = Placement.lampTopLeft(pill: pill, saved: CGPoint(x: 2329, y: -80), size: lampSize, displays: displays)
        XCTAssertEqual(tl, CGPoint(x: 1920 - 627, y: 1000))
        // Its own place on the pill's display: there.
        let own = Placement.lampTopLeft(pill: pill, saved: CGPoint(x: 400, y: 900), size: lampSize, displays: displays)
        XCTAssertEqual(own, CGPoint(x: 400, y: 900))
        // The pill beside the Dock, the lamp's place on the portrait display: the main display,
        // moved up above the Dock.
        let dock = Placement.lampTopLeft(pill: CGRect(x: 800, y: 20, width: 90, height: 24),
                                         saved: CGPoint(x: 2329, y: -80), size: lampSize, displays: displays)
        XCTAssertEqual(dock, CGPoint(x: 800, y: 70 + 408))
        // The pill on the portrait display, the lamp's place on the main one: the portrait display.
        let right = Placement.lampTopLeft(pill: CGRect(x: 2500, y: -300, width: 90, height: 24),
                                          saved: CGPoint(x: 400, y: 900), size: lampSize, displays: displays)
        XCTAssertEqual(right, CGPoint(x: 1920 + 1080 - 627, y: -276))
        // The pill on no display: the lamp keeps its place.
        XCTAssertNil(Placement.lampTopLeft(pill: CGRect(x: -900, y: -900, width: 90, height: 24),
                                           saved: nil, size: lampSize, displays: displays))
    }

    func testPillGoesToTheLampsDisplay() {
        let lamp = CGRect(x: 2100, y: -400, width: 627, height: 408)
        XCTAssertFalse(Placement.pillKeepsPlace(lamp: lamp, saved: CGPoint(x: 1606, y: 461), displays: displays))
        XCTAssertTrue(Placement.pillKeepsPlace(lamp: lamp, saved: CGPoint(x: 2500, y: 500), displays: displays))
        XCTAssertFalse(Placement.pillKeepsPlace(lamp: lamp, saved: nil, displays: displays))
        // The lamp on no display (one just went away): the pill keeps its place.
        XCTAssertTrue(Placement.pillKeepsPlace(lamp: CGRect(x: -3000, y: -3000, width: 627, height: 408),
                                               saved: CGPoint(x: 1606, y: 461), displays: displays))
    }

    func testPreviewOpensOnTheLampsDisplay() {
        let lamp = CGRect(x: 1200, y: 600, width: 627, height: 408)
        XCTAssertFalse(Placement.previewKeepsPlace(lamp: lamp, saved: CGRect(x: 2000, y: -600, width: 800, height: 600), displays: displays))
        XCTAssertTrue(Placement.previewKeepsPlace(lamp: lamp, saved: CGRect(x: 100, y: 300, width: 800, height: 600), displays: displays))
        XCTAssertFalse(Placement.previewKeepsPlace(lamp: lamp, saved: nil, displays: displays))
        XCTAssertTrue(Placement.previewKeepsPlace(lamp: CGRect(x: -3000, y: -3000, width: 627, height: 408),
                                                  saved: CGRect(x: 100, y: 300, width: 800, height: 600), displays: displays))
    }
}

final class InstallTests: XCTestCase {
    let plugin = "/Users/me/.config/herdr/plugins/github-installations/trustxai.switchlamp-178ade7ebef0"
    var root: String { plugin + "/61020-0/checkout" }
    var current: String { root + "/dist/Switchlamp.app" }
    let all: (String) -> Bool = { _ in true }

    func testAnOlderInstallHandsOffToTheCurrentOne() {
        let old = plugin + "/57673-0/checkout/dist/Switchlamp.app"
        XCTAssertEqual(Install.handoffTarget(bundle: old, currentRoot: root, exists: all), current)
        // Trailing slashes and dots do not change it.
        XCTAssertEqual(Install.handoffTarget(bundle: old + "/", currentRoot: root + "/./", exists: all), current)
    }

    func testTheCurrentInstallKeepsRunning() {
        XCTAssertNil(Install.handoffTarget(bundle: current, currentRoot: root, exists: all))
        XCTAssertNil(Install.handoffTarget(bundle: current + "/", currentRoot: root, exists: all))
    }

    func testABuildOutsideHerdrKeepsRunning() {
        XCTAssertNil(Install.handoffTarget(bundle: "/Users/me/lamp-dev/dist/Switchlamp.app", currentRoot: root, exists: all))
        // Another plugin's directory with a similar name is not this plugin's.
        XCTAssertNil(Install.handoffTarget(bundle: plugin + "-x/1-0/checkout/dist/Switchlamp.app", currentRoot: root, exists: all))
    }

    func testNothingToHandOffTo() {
        let old = plugin + "/57673-0/checkout/dist/Switchlamp.app"
        // herdr did not answer, the current app is not built, or the layout is not herdr's.
        XCTAssertNil(Install.handoffTarget(bundle: old, currentRoot: nil, exists: all))
        XCTAssertNil(Install.handoffTarget(bundle: old, currentRoot: root, exists: { _ in false }))
        XCTAssertNil(Install.handoffTarget(bundle: old, currentRoot: plugin + "/61020-0", exists: all))
        XCTAssertNil(Install.handoffTarget(bundle: "/a/b/dist/Switchlamp.app", currentRoot: "/checkout", exists: all))
    }
}
