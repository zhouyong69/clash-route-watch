import Foundation
@main struct CoreChecks {
    static func main() throws {
        let rules = [Rule(match:"suffix",value:"example.com",require_all:["Group","Node"]), Rule(match:"keyword",value:"example",require_all:["Node","Group"])]
        func row(_ id: String,_ host: String?,_ chain: [String], sniff: String? = nil) -> Connection {
            Connection(id:id,metadata:Metadata(host:host,sniffHost:sniff),chains:chain)
        }
        let old = row("a","API.Example.com.",["DIRECT"])
        let good = row("b",nil,["Node","Group"],sniff:"api.example.com")
        var h = History()
        func poll(_ connections: [Connection]) -> [Event] {
            h.update(inspect(Snapshot(connections:connections),rules), at:Date())
        }
        assert(poll([old]).count == 1)
        assert(poll([old,good]).isEmpty && h.events.first?.outcome == nil)
        assert(poll([good]).isEmpty && h.events.first?.outcome == "ended")
        assert(poll([old]).count == 1)
        assert(poll([row("a","api.example.com",["Group","Node"])]).isEmpty && h.events.first?.outcome == "expected")
        let boundary = [row("1","badexample.com",[]),row("2",nil,[]),row("3","Example.com.evil",[])]
        assert(inspect(Snapshot(connections:boundary),[rules[0]]).isEmpty)
        // Compare the Swift evaluator with the Python CLI's matcher on shared inputs.
        if CommandLine.arguments.count == 3 {
            let config = try Config.read(URL(fileURLWithPath:CommandLine.arguments[1]))
            let snapshot = try JSONDecoder().decode(Snapshot.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[2])))
            for r in inspect(snapshot,config.checks) {
                for issue in r.issues { print(r.id + "|" + issue.missing.joined(separator:",")) }
            }
        }
        print("OK")
    }
}
