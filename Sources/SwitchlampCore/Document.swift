import Foundation

/// One line of `switchboard --watch --json`: the `switchboard-rows/1` document.
///
/// Switchboard owns the data and its order. Switchlamp never re-sorts and never decides what
/// is `done`: it draws what this says. Unknown keys are ignored, so additive changes on the
/// Switchboard side keep working.
public struct RowsDocument: Decodable, Equatable {
    public static let schema = "switchboard-rows/1"

    public let schema: String
    public let ts: Double?
    public let version: String?
    public let error: String?
    public let machines: [Machine]
    public let rows: [Row]

    enum CodingKeys: String, CodingKey { case schema, ts, version, error, machines, rows }

    public init(schema: String = RowsDocument.schema, ts: Double? = nil, version: String? = nil,
                error: String? = nil, machines: [Machine] = [], rows: [Row] = []) {
        self.schema = schema
        self.ts = ts
        self.version = version
        self.error = error
        self.machines = machines
        self.rows = rows
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try c.decode(String.self, forKey: .schema)
        ts = try c.decodeIfPresent(Double.self, forKey: .ts)
        version = try c.decodeIfPresent(String.self, forKey: .version)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        // A machine or a row that does not decode is dropped, not the whole document: one odd
        // entry from a remote machine must not blank the window.
        machines = (try c.decodeIfPresent([Lenient<Machine>].self, forKey: .machines) ?? []).compactMap(\.value)
        rows = (try c.decodeIfPresent([Lenient<Row>].self, forKey: .rows) ?? []).compactMap(\.value)
    }

    /// The major version this build understands. A `switchboard-rows/2` is refused rather than
    /// misread.
    public var isSupported: Bool { schema == RowsDocument.schema }
}

public struct Machine: Decodable, Equatable {
    public enum State: String, Decodable { case ok, pending, stale, down }

    public let id: String
    public let label: String
    public let state: State
    public let age: String?

    public init(id: String, label: String, state: State, age: String? = nil) {
        self.id = id
        self.label = label
        self.state = state
        self.age = age
    }

    enum CodingKeys: String, CodingKey { case id, label, state, age }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decode(String.self, forKey: .label)
        // An unknown state reads as pending: shown as not ready, never as fine.
        state = State(rawValue: (try c.decodeIfPresent(String.self, forKey: .state)) ?? "") ?? .pending
        age = try c.decodeIfPresent(String.self, forKey: .age)
    }
}

public struct Row: Decodable, Equatable {
    public enum Kind: String, Decodable { case agent, terminal }
    public enum Status: String, Decodable { case blocked, done, working, idle, unknown, shell }

    public let id: String
    public let kind: Kind
    public let status: Status
    public let machineID: String
    public let machine: String
    public let workspace: String
    public let tab: String
    public let tabNamed: Bool
    public let pane: String
    public let agent: String
    public let title: String
    public let cwd: String

    public init(id: String, kind: Kind = .agent, status: Status, machineID: String = "", machine: String,
                workspace: String, tab: String, tabNamed: Bool = true, pane: String = "",
                agent: String = "claude", title: String = "", cwd: String = "") {
        self.id = id
        self.kind = kind
        self.status = status
        self.machineID = machineID
        self.machine = machine
        self.workspace = workspace
        self.tab = tab
        self.tabNamed = tabNamed
        self.pane = pane
        self.agent = agent
        self.title = title
        self.cwd = cwd
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, status, machine, workspace, tab, pane, agent, title, cwd
        case machineID = "machine_id"
        case tabNamed = "tab_named"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(Kind.self, forKey: .kind)
        status = Status(rawValue: (try c.decodeIfPresent(String.self, forKey: .status)) ?? "") ?? .unknown
        machineID = try c.decodeIfPresent(String.self, forKey: .machineID) ?? ""
        machine = try c.decodeIfPresent(String.self, forKey: .machine) ?? ""
        workspace = try c.decodeIfPresent(String.self, forKey: .workspace) ?? ""
        tab = try c.decodeIfPresent(String.self, forKey: .tab) ?? ""
        tabNamed = try c.decodeIfPresent(Bool.self, forKey: .tabNamed) ?? true
        pane = try c.decodeIfPresent(String.self, forKey: .pane) ?? ""
        agent = try c.decodeIfPresent(String.self, forKey: .agent) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        cwd = try c.decodeIfPresent(String.self, forKey: .cwd) ?? ""
    }
}

/// Decodes a value or nothing, so one bad array element does not fail the array.
struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

public enum DocumentError: Error, Equatable {
    case notJSON
    case unsupportedSchema(String)
}

public extension RowsDocument {
    /// Parses one stream line. Throws on a line that is not a document or has another schema.
    /// The schema is read on its own first: a `/2` that changes the shape of the rows must say
    /// "update Switchlamp", not fail as a line that is not JSON.
    static func parse(line: Data) throws -> RowsDocument {
        struct Header: Decodable { let schema: String }
        guard let header = try? JSONDecoder().decode(Header.self, from: line) else {
            throw DocumentError.notJSON
        }
        guard header.schema == RowsDocument.schema else {
            throw DocumentError.unsupportedSchema(header.schema)
        }
        do {
            return try JSONDecoder().decode(RowsDocument.self, from: line)
        } catch {
            throw DocumentError.notJSON
        }
    }
}
