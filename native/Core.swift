import Foundation

struct Problem: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
func tr(_ en: String, _ zh: String) -> String {
    Locale.preferredLanguages.first?.hasPrefix("zh") == true ? zh : en
}
struct Rule: Codable { var match: String; var value: String; var require_all: [String] }
struct Config: Codable {
    var checks: [Rule]
    var interval_seconds, cooldown_seconds: Double?
    var notifications: Bool?
    var core_config, socket_path, controller: String?
    static func read(_ url: URL) throws -> Config {
        let c = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard (c.interval_seconds ?? 3) > 0, (c.cooldown_seconds ?? 300) > 0, !c.checks.isEmpty,
              c.checks.allSatisfy({ ["exact","suffix","keyword"].contains($0.match) && !$0.value.isEmpty && !$0.require_all.isEmpty && !$0.require_all.contains("") }) else {
            throw Problem(tr("Invalid monitoring rules or interval.", "监控规则或间隔无效。"))
        }
        return c
    }
}
struct Metadata: Decodable { let host, sniffHost: String? }
struct Connection: Decodable { let id: String; let metadata: Metadata?; let chains: [String]? }
struct Snapshot: Decodable { let connections: [Connection] }
struct Issue: Hashable, Codable { let host: String; let chain, missing: [String] }
struct Row: Identifiable { let id, host: String; let chain, expected: [String]; let issues: Set<Issue> }
func normalized(_ s: String) -> String {
    var value = s.lowercased()
    while value.last == "." { value.removeLast() }
    var url = URLComponents()
    url.scheme = "http"; url.host = value
    return url.url?.host ?? value
}
func inspect(_ snapshot: Snapshot, _ rules: [Rule]) -> [Row] {
    snapshot.connections.compactMap { c in
        guard let raw = [c.metadata?.host,c.metadata?.sniffHost].compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return nil }
        let host = normalized(raw), chain = c.chains ?? []
        var issues = Set<Issue>(), expected = Set<String>()
        for rule in rules {
            let value = normalized(rule.value)
            let matches = rule.match == "exact" ? host == value : rule.match == "suffix" ? host == value || host.hasSuffix("." + value) : host.contains(value)
            guard matches else { continue }
            expected.formUnion(rule.require_all)
            let missing = Set(rule.require_all).subtracting(chain).sorted()
            if !missing.isEmpty { issues.insert(Issue(host: host, chain: chain, missing: missing)) }
        }
        return expected.isEmpty ? nil : Row(id: c.id, host: host, chain: chain, expected: expected.sorted(), issues: issues)
    }.sorted { ($0.host,$0.id) < ($1.host,$1.id) }
}
struct Event: Codable, Identifiable {
    var id = UUID()
    let issue: Issue
    let first: Date
    var last: Date
    var ids: Set<String>
    var outcome: String?
}
struct History {
    var events: [Event] = []
    mutating func update(_ rows: [Row], at now: Date) -> [Event] {
        var current = [Issue:Set<String>]()
        for r in rows { for issue in r.issues { current[issue,default: []].insert(r.id) } }
        var added = [Event]()
        for i in events.indices where events[i].outcome == nil {
            let old = events[i]
            if let ids = current.removeValue(forKey: old.issue) {
                events[i].ids = ids; events[i].last = now
            } else {
                let remaining = rows.filter { old.ids.contains($0.id) && $0.host == old.issue.host }
                events[i].outcome = remaining.contains(where: { $0.issues.isEmpty }) ? "expected" : remaining.isEmpty ? "ended" : "changed"
            }
        }
        for (issue,ids) in current {
            let event = Event(issue: issue, first: now, last: now, ids: ids)
            events.insert(event, at: 0); added.append(event)
        }
        var closed = 0
        events = events.filter { if $0.outcome == nil { return true }; closed += 1; return closed <= 100 }
        return added
    }
}
func fetch(_ c: Config) throws -> Snapshot {
    let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/io.github.clash-verge-rev.clash-verge-rev/clash-verge.yaml")
    let yaml = try String(contentsOfFile: c.core_config ?? base.path, encoding: .utf8)
    var settings = [String:String]()
    for line in yaml.components(separatedBy: .newlines) {
        guard let colon = line.firstIndex(of: ":") else { continue }
        let key = String(line[..<colon])
        guard ["external-controller","external-controller-unix","secret"].contains(key) else { continue }
        var v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        if v.hasPrefix("\"") { v = try JSONDecoder().decode(String.self, from: Data(v.utf8)) }
        else if v.count >= 2 && v.first == "'" && v.last == "'" { v = String(v.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'") }
        else { v = v.components(separatedBy: " #")[0] }
        settings[key] = v
    }
    let socket = c.socket_path ?? settings["external-controller-unix"] ?? ""
    var args = ["-q","--noproxy","*","--fail","--silent","--max-time","5","--header","@-"]
    if !socket.isEmpty { args += ["--unix-socket",socket,"http://localhost/connections"] }
    else {
        let address = c.controller ?? settings["external-controller"] ?? ""
        guard let u = URLComponents(string: address.contains("://") ? address : "http://" + address),
              ["http","https"].contains(u.scheme), let host = u.host, u.user == nil, u.password == nil,
              u.query == nil, u.fragment == nil else { throw Problem(tr("Invalid controller address.", "控制接口地址无效。")) }
        var ip = in_addr()
        guard host == "localhost" || ["::1","[::1]"].contains(host) || (inet_pton(AF_INET,host,&ip) == 1 && UInt32(bigEndian:ip.s_addr) >> 24 == 127) else { throw Problem(tr("Use a loopback controller.", "请使用本机控制接口。")) }
        args.append(u.url!.appendingPathComponent("connections").absoluteString)
    }
    let secret = settings["secret"] ?? ""
    guard !secret.contains(where: { $0.isNewline }) else { throw Problem("Invalid controller secret") }
    let p = Process(), output = Pipe(), input = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/curl"); p.arguments = args
    p.standardOutput = output; p.standardError = FileHandle.nullDevice; p.standardInput = input
    try p.run()
    try input.fileHandleForWriting.write(contentsOf: Data(("Authorization: Bearer " + secret + "\n").utf8))
    try input.fileHandleForWriting.close()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { throw Problem(tr("Clash controller unavailable", "Clash 控制接口不可用") + " (curl \(p.terminationStatus))") }
    return try JSONDecoder().decode(Snapshot.self, from: data)
}
