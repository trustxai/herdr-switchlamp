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
    func layout(_ statuses: [Row.Status], live: Bool = true, message: String? = nil) -> Layout {
        Layout(entries: [], agents: statuses.count,
               blocked: statuses.filter { $0 == .blocked }.count,
               done: statuses.filter { $0 == .done }.count,
               working: statuses.filter { $0 == .working }.count,
               footer: nil, message: message, live: live)
    }

    func testSegmentsInOrderWithoutZeros() {
        let p = Pill.make(layout([.working, .done, .idle, .blocked, .done]))
        XCTAssertEqual(p.segments, [Pill.Segment(status: .blocked, count: 1),
                                    Pill.Segment(status: .done, count: 2),
                                    Pill.Segment(status: .working, count: 1)])
        XCTAssertNil(p.text)
        XCTAssertEqual(Pill.make(layout([.done, .idle])).segments, [Pill.Segment(status: .done, count: 1)])
    }

    func testTextWhenNothingMoves() {
        XCTAssertEqual(Pill.make(layout([.idle, .idle, .unknown])).text, "3 idle")
        XCTAssertEqual(Pill.make(layout([])).text, "no agents")
        XCTAssertEqual(Pill.make(layout([], live: false)).text, "offline")
        XCTAssertEqual(Pill.make(layout([], live: false, message: "Switchboard not found")).text, "offline")
        // Stale counts are kept, drawn dimmed.
        let stale = Pill.make(layout([.done], live: false))
        XCTAssertEqual(stale.count(.done), 1)
        XCTAssertFalse(stale.live)
    }

    func testFlash() {
        let base = Pill.make(layout([.done, .working, .idle]))
        XCTAssertEqual(Pill.flash(from: base, to: Pill.make(layout([.done, .done, .idle]))), .done)
        XCTAssertEqual(Pill.flash(from: base, to: Pill.make(layout([.done, .blocked, .idle]))), .blocked)
        XCTAssertEqual(Pill.flash(from: base, to: Pill.make(layout([.blocked, .done, .done]))), .blocked)
        XCTAssertNil(Pill.flash(from: base, to: Pill.make(layout([.working, .working, .idle]))))
        XCTAssertNil(Pill.flash(from: base, to: Pill.make(layout([.idle, .working, .idle]))))
        XCTAssertNil(Pill.flash(from: nil, to: base))
        XCTAssertNil(Pill.flash(from: base, to: Pill.make(layout([.done, .done], live: false))))
        XCTAssertNil(Pill.flash(from: Pill.make(layout([.idle], live: false)), to: base))
    }

    func testCollapse() {
        let ghostty = "com.mitchellh.ghostty"
        XCTAssertTrue(Collapse.collapsed(enabled: true, frontmost: ghostty, apps: Collapse.defaultApps, openedByHand: false))
        XCTAssertFalse(Collapse.collapsed(enabled: true, frontmost: "com.google.Chrome", apps: Collapse.defaultApps, openedByHand: false))
        XCTAssertFalse(Collapse.collapsed(enabled: true, frontmost: ghostty, apps: Collapse.defaultApps, openedByHand: true))
        XCTAssertFalse(Collapse.collapsed(enabled: false, frontmost: ghostty, apps: Collapse.defaultApps, openedByHand: false))
        XCTAssertFalse(Collapse.collapsed(enabled: true, frontmost: nil, apps: Collapse.defaultApps, openedByHand: false))
        XCTAssertTrue(Collapse.collapsed(enabled: true, frontmost: "com.googlecode.iterm2",
                                         apps: ["com.googlecode.iterm2"], openedByHand: false))
    }
}

