// Simple logic to block updates in the Steam client, if
// a user wants to.

import Foundation

enum UpdateBlock {
    static let step = "Block client updates"

    static let key = "BootStrapperInhibitUpdateOnLaunch"

    static var paths: [URL] {
        [SupportPaths.Steam.configFile, SupportPaths.Steam.innerConfigFile]
    }

    static func isPresent(at urls: [URL] = paths) -> Bool {
        guard let required = urls.first, let data = try? Data(contentsOf: required) else { return false }
        return lines(of: data).compactMap(value(of:)).last == "enable"
    }

    // The file is edited as bytes. A String would treat CRLF as one character, so splitting
    // on "\n" would miss it, and text that is not UTF-8 could not be written back.
    private static let newline = UInt8(ascii: "\n")
    private static let carriageReturn = UInt8(ascii: "\r")

    private static func lines(of data: Data) -> [Data] {
        data.split(separator: newline, omittingEmptySubsequences: false).map { Data($0) }
    }

    private static func joined(_ lines: [Data]) -> Data {
        Data(lines.joined(separator: [newline]))
    }

    private static func value(of line: Data) -> String? {
        let parts = String(decoding: line, as: UTF8.self)
            .split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              parts[0].trimmingCharacters(in: .whitespacesAndNewlines) == key else { return nil }
        return parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func blocked(_ data: Data) -> Data {
        let setting = Data("\(key)=enable".utf8)
        let ending = Data([carriageReturn])
        let original = lines(of: data)
        var seen = false
        var out: [Data] = []
        for line in original {
            guard value(of: line) != nil else {
                out.append(line)
                continue
            }
            if !seen {
                out.append(line.last == carriageReturn ? setting + ending : setting)
                seen = true
            }
        }
        guard !seen else { return joined(out) }
        let usesCRLF = original.contains { $0.last == carriageReturn }
        if out.last?.isEmpty == true {
            out.removeLast()
        } else if usesCRLF, let last = out.popLast() {
            out.append(last + ending)
        }
        out.append(usesCRLF ? setting + ending : setting)
        out.append(Data())
        return joined(out)
    }

    private static func unblocked(_ data: Data) -> Data {
        joined(lines(of: data).filter { value(of: $0) == nil })
    }

    // nil when there is no file. A file that is there but cannot be read, or is not a plain
    // text file, is an error: treating it as empty is how its settings were lost.
    private static func existing(at url: URL) throws -> Data? {
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw StepFailure(step: step, detail: "\(path) could not be read, so it was left unchanged. "
                + error.localizedDescription)
        }
        guard !data.contains(0) else {
            throw StepFailure(step: step, detail: "\(path) is not a plain text file, so it was left unchanged.")
        }
        return data
    }

    // Atomic, so an interrupted write cannot truncate the file. A link keeps pointing at its target.
    private static func save(_ data: Data, to url: URL) throws {
        let target = url.resolvingSymlinksInPath()
        let path = target.path(percentEncoded: false)
        // Replacing a file needs only its folder's permission, so a read-only file has to be asked about.
        let files = FileManager.default
        guard !files.fileExists(atPath: path) || files.isWritableFile(atPath: path) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try data.write(to: target, options: .atomic)
    }

    @discardableResult
    static func write(to urls: [URL] = paths) throws -> [String] {
        guard let required = urls.first else { return [] }

        let current = try existing(at: required) ?? Data()
        do {
            try FileManager.default.createDirectory(
                at: required.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try save(blocked(current), to: required)
        } catch let error as NSError where error.code == NSFileWriteNoPermissionError {
            throw WriteRefused(path: required.path(percentEncoded: false))
        } catch {
            throw StepFailure(
                step: step,
                detail: "\(required.path(percentEncoded: false)) could not be written. "
                    + error.localizedDescription
            )
        }

        var written = [required.path(percentEncoded: false)]
        for url in urls.dropFirst() {
            let parent = url.deletingLastPathComponent()
            guard FileManager.default.fileExists(atPath: parent.path(percentEncoded: false)) else { continue }
            guard (try? save(blocked(existing(at: url) ?? Data()), to: url)) != nil else { continue }
            written.append(url.path(percentEncoded: false))
        }
        return written
    }

    @discardableResult
    static func remove(from urls: [URL] = paths) throws -> [String] {
        let files = FileManager.default
        var removed: [String] = []
        for url in urls {
            let path = url.path(percentEncoded: false)
            // Left alone rather than refused, so a file this never wrote cannot stop Repair or Remove.
            let data: Data
            do {
                guard let found = try existing(at: url) else { continue }
                data = found
            } catch {
                AppLog.note("update block: \(error.localizedDescription)")
                continue
            }
            let kept = unblocked(data)
            guard kept != data else { continue }
            try WriteRefused.catching(path) {
                if kept.allSatisfy({ [0x20, 0x09, newline, carriageReturn].contains($0) }) {
                    try files.removeItem(at: url)
                } else {
                    try save(kept, to: url)
                }
            }
            removed.append(path)
        }
        return removed
    }
}
