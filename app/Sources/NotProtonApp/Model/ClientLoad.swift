// Whether the running Steam actually carries NotProton, read from the log the dylib writes

import Foundation

enum ClientLoad: Equatable, Sendable {
    case notRunning
    // Running without the dylib, or started before the tool list last changed.
    case needsRestart
    case starting
    case loaded
    case incomplete(String)

    static var log: URL { SupportPaths.support.appending(path: "notproton.log") }

    static func current(toolsChanged: Date?, log: URL = ClientLoad.log) -> ClientLoad {
        let pids = SteamBundle.runningPIDs
        guard !pids.isEmpty else { return .notRunning }
        let text = (try? Data(contentsOf: log, options: .mappedIfSafe)).map { String(decoding: $0, as: UTF8.self) }
        return read(log: text ?? "", pids: pids, toolsChanged: toolsChanged)
    }

    // The log keeps every launch, so only the last start of a process that is still running counts.
    static func read(log: String, pids: Set<Int32>, toolsChanged: Date?) -> ClientLoad {
        guard !pids.isEmpty else { return .notRunning }
        let lines = log.split(separator: "\n")
        guard let start = lines.lastIndex(where: { $0.contains(" np_init: loaded into ") }),
              let pid = lines[start].firstMatch(of: #/\(pid ([0-9]+)\)/#).flatMap({ Int32($0.output.1) }),
              pids.contains(pid)
        else { return .needsRestart }

        if let toolsChanged, let started = date(of: lines[start]), started < toolsChanged.addingTimeInterval(-1) {
            return .needsRestart
        }

        var client = false
        var interface = false
        for line in lines[start...] {
            if line.contains("] error install_thread:") || line.contains("its hooks stay off") {
                return .incomplete(message(of: line))
            }
            guard let hooks = line.firstMatch(of: #/ hooks: (steamui )?([0-9]+)/([0-9]+) installed/#) else { continue }
            guard let landed = Int(hooks.output.2), let total = Int(hooks.output.3), landed == total, total > 0 else {
                return .incomplete(message(of: line))
            }
            if hooks.output.1 == nil { client = true } else { interface = true }
        }
        return client && interface ? .loaded : .starting
    }

    private static func date(of line: Substring) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return format.date(from: String(line.prefix(19)))
    }

    private static func message(of line: Substring) -> String {
        guard let prefix = line.range(of: "[notproton] ") else { return String(line) }
        return String(line[prefix.upperBound...].drop { $0 != " " }.dropFirst())
    }
}
