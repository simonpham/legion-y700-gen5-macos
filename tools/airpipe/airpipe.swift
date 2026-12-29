// tools/airpipe: how fast a device is found and data runs over AirDrop's radio connection (awdl0), without AirDrop's dialogs. Apple's public way there:
// Network.framework with peer to peer. airpipe listen|send SECONDS NAME [SERVICE], the same new NAME on both sides: macOS still lists the listener
// of an earlier run for a while, and a sender that takes it finds nobody there. Nothing is kept of what arrives; it is all zeros.
// The radio itself announces only services with airdrop, airplay or raop in their name, so ours is called like that and is found as AirDrop's is; another
// SERVICE (_y700pipe._tcp) is found only by a question to everybody, which has to fall into a time both sides are there.
import Foundation
import Network

setvbuf(stdout, nil, _IOLBF, 0)
let arguments = CommandLine.arguments
guard (4...5).contains(arguments.count), let seconds = Double(arguments[2]), ["listen", "send"].contains(arguments[1]) else {
    print("airpipe listen|send SECONDS NAME [SERVICE]"); exit(1)
}
let service = arguments.count > 4 ? arguments[4] : "_y700airdrop._tcp", name = arguments[3], queue = DispatchQueue(label: "airpipe"), start = Date()
var first: Date?, last = Date(), bytes = 0, longest = 0.0

func since(_ from: Date) -> String { String(format: "%.2f s", Date().timeIntervalSince(from)) }
func parameters() -> NWParameters {
    let p = NWParameters.tcp
    p.includePeerToPeer = true
    return p
}
func report(_ what: String) {
    guard let first else { print("\(what) nothing"); return }
    let time = max(last.timeIntervalSince(first), 0.001)
    print(String(format: "%@ %.2f MB in %.1f s, %.1f Mbit/s, longest pause %.2f s", what, Double(bytes) / 1e6, time, Double(bytes) * 8 / 1e6 / time, longest))
}
func count(_ n: Int) {
    let now = Date()
    if first == nil { first = now } else { longest = max(longest, now.timeIntervalSince(last)) }
    last = now; bytes += n
}
func take(_ c: NWConnection) {
    c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 18) { data, _, done, error in
        if let data { count(data.count) }
        if !done && error == nil { take(c) }
    }
}
let block = Data(count: 1 << 16)
func give(_ c: NWConnection) {
    c.send(content: block, completion: .contentProcessed { error in if error == nil { count(block.count); give(c) } })
}

var listener: NWListener?, browser: NWBrowser?, connection: NWConnection?
if arguments[1] == "listen" {
    listener = try NWListener(using: parameters())
    listener!.service = NWListener.Service(name: name, type: service)
    listener!.newConnectionHandler = { c in
        let way = c.currentPath?.availableInterfaces.first?.name ?? "?"
        print("connected after \(since(start)) \(way)"); c.start(queue: queue); take(c); connection = c
    }
    listener!.start(queue: queue)
} else {
    browser = NWBrowser(for: .bonjour(type: service, domain: nil), using: parameters())
    browser!.browseResultsChangedHandler = { results, _ in
        for r in results where connection == nil {
            guard case .service(name, _, _, _) = r.endpoint, let radio = r.interfaces.first(where: { $0.name.hasPrefix("awdl") }) else { continue }
            print("found after \(since(start))")
            let p = parameters(); p.requiredInterface = radio
            let c = NWConnection(to: r.endpoint, using: p), asked = Date()
            c.stateUpdateHandler = { state in
                if case .ready = state { print("connected after \(since(asked)) more, by \(c.currentPath?.availableInterfaces.first?.name ?? "?")"); give(c) }
                if case .failed(let e) = state { print("failed: \(e)"); exit(2) }
            }
            c.start(queue: queue); connection = c
        }
    }
    browser!.start(queue: queue)
}
queue.asyncAfter(deadline: .now() + seconds) { report(arguments[1] == "listen" ? "received" : "sent"); connection?.cancel(); listener?.cancel()
    queue.asyncAfter(deadline: .now() + 0.5) { exit(first == nil ? 3 : 0) } }
dispatchMain()
