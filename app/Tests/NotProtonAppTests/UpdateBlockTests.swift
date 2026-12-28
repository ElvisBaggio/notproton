import Foundation
import Testing

@testable import NotProtonApp

@Suite("Update block")
struct UpdateBlockTests {

    @Test("Writing the block writes the required copy and the best-effort one")
    func writesBothCopies() throws {
        let work = try scratchDirectory("cfg")
        defer { try? FileManager.default.removeItem(at: work) }

        let required = work.appending(path: "Steam/steam.cfg")
        let inner = work.appending(path: "Steam/Steam.AppBundle/Steam/Contents/MacOS/steam.cfg")
        try FileManager.default.createDirectory(
            at: inner.deletingLastPathComponent(), withIntermediateDirectories: true
        )

        let written = try UpdateBlock.write(to: [required, inner])

        #expect(written.count == 2)
        for url in [required, inner] {
            let text = try String(contentsOf: url, encoding: .utf8)
            #expect(text == "BootStrapperInhibitUpdateOnLaunch=enable\n")
        }
    }

    // The client owns that directory. Creating it would leave a config file somewhere the
    // client is not installed, which is worse than not writing the best-effort copy.
    @Test("The best-effort copy is skipped when the client directory is not there")
    func skipsBestEffortWhenDirectoryAbsent() throws {
        let work = try scratchDirectory("cfg")
        defer { try? FileManager.default.removeItem(at: work) }

        let required = work.appending(path: "Steam/steam.cfg")
        let inner = work.appending(path: "no-client-here/steam.cfg")

        let written = try UpdateBlock.write(to: [required, inner])

        #expect(written == [required.path(percentEncoded: false)])
        #expect(!FileManager.default.fileExists(atPath: inner.path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(
            atPath: inner.deletingLastPathComponent().path(percentEncoded: false)
        ), "a directory was created where the client is not installed")
    }

    @Test("Presence is decided by the required copy only")
    func presenceFollowsRequiredCopy() throws {
        let work = try scratchDirectory("cfg")
        defer { try? FileManager.default.removeItem(at: work) }

        let required = work.appending(path: "steam.cfg")
        let inner = work.appending(path: "inner/steam.cfg")
        #expect(UpdateBlock.isPresent(at: [required, inner]) == false)

        try UpdateBlock.write(to: [required])
        #expect(UpdateBlock.isPresent(at: [required, inner]))

        // A file that exists but says something else is not the block.
        try Data("SomethingElse=1\n".utf8).write(to: required)
        #expect(UpdateBlock.isPresent(at: [required, inner]) == false)
    }

    @Test("Removing the block takes every copy it finds and ignores the rest")
    func removesEveryCopy() throws {
        let work = try scratchDirectory("cfg")
        defer { try? FileManager.default.removeItem(at: work) }

        let present = work.appending(path: "steam.cfg")
        let absent = work.appending(path: "inner/steam.cfg")
        try UpdateBlock.write(to: [present])

        let removed = try UpdateBlock.remove(from: [present, absent])

        #expect(removed == [present.path(percentEncoded: false)])
        #expect(!FileManager.default.fileExists(atPath: present.path(percentEncoded: false)))
        #expect(try UpdateBlock.remove(from: [present, absent]).isEmpty)
    }

    @Test("Writing over an existing block leaves one block, not two")
    func writeIsIdempotent() throws {
        let work = try scratchDirectory("cfg")
        defer { try? FileManager.default.removeItem(at: work) }

        let required = work.appending(path: "steam.cfg")
        try UpdateBlock.write(to: [required])
        try UpdateBlock.write(to: [required])

        let text = try String(contentsOf: required, encoding: .utf8)
        #expect(text == "BootStrapperInhibitUpdateOnLaunch=enable\n")
    }

    // The block being present used to mean the key appearing anywhere in the file, so a
    // config that turns it off read as one that turns it on.
    @Test("The key set to anything but enable is not a block")
    func disabledKeyIsNotABlock() throws {
        let work = try scratchDirectory("cfg")
        defer { try? FileManager.default.removeItem(at: work) }
        let cfg = work.appending(path: "steam.cfg")

        try Data("BootStrapperInhibitUpdateOnLaunch=disable\n".utf8).write(to: cfg)
        #expect(UpdateBlock.isPresent(at: [cfg]) == false)

        // A later line is the one that takes effect.
        try Data("BootStrapperInhibitUpdateOnLaunch=enable\nBootStrapperInhibitUpdateOnLaunch=disable\n".utf8)
            .write(to: cfg)
        #expect(UpdateBlock.isPresent(at: [cfg]) == false)

        try Data("BootStrapperInhibitUpdateOnLaunch=enable\n".utf8).write(to: cfg)
        #expect(UpdateBlock.isPresent(at: [cfg]))
    }

    // steam.cfg is the client's file. Writing the block replaced it outright and removing the
    // block deleted it, either of which threw away settings nothing to do with NotProton.
    @Test("Blocking and unblocking leave the rest of the file alone")
    func otherSettingsSurvive() throws {
        let work = try scratchDirectory("cfg")
        defer { try? FileManager.default.removeItem(at: work) }
        let cfg = work.appending(path: "steam.cfg")
        try Data("BootStrapperInhibitAll=enable\nSomethingElse=1\n".utf8).write(to: cfg)

        try UpdateBlock.write(to: [cfg])
        var text = try String(contentsOf: cfg, encoding: .utf8)
        #expect(text == "BootStrapperInhibitAll=enable\nSomethingElse=1\nBootStrapperInhibitUpdateOnLaunch=enable\n")
        #expect(UpdateBlock.isPresent(at: [cfg]))

        try UpdateBlock.remove(from: [cfg])
        text = try String(contentsOf: cfg, encoding: .utf8)
        #expect(text == "BootStrapperInhibitAll=enable\nSomethingElse=1\n")
        #expect(FileManager.default.fileExists(atPath: cfg.path(percentEncoded: false)))
    }

    // Turning the block on where it is turned off changes that line rather than adding a
    // second one under it, since the last line is the one that counts.
    @Test("Blocking replaces a line that turned the block off")
    func blockingReplacesADisabledLine() throws {
        let work = try scratchDirectory("cfg")
        defer { try? FileManager.default.removeItem(at: work) }
        let cfg = work.appending(path: "steam.cfg")
        try Data("BootStrapperInhibitUpdateOnLaunch=disable\nOther=2\n".utf8).write(to: cfg)

        try UpdateBlock.write(to: [cfg])

        #expect(try String(contentsOf: cfg, encoding: .utf8)
            == "BootStrapperInhibitUpdateOnLaunch=enable\nOther=2\n")
    }

    @Test("A file holding nothing but the block is removed with it")
    func aFileOfOnlyTheBlockGoes() throws {
        let work = try scratchDirectory("cfg")
        defer { try? FileManager.default.removeItem(at: work) }
        let cfg = work.appending(path: "steam.cfg")

        try UpdateBlock.write(to: [cfg])
        let removed = try UpdateBlock.remove(from: [cfg])

        #expect(removed == [cfg.path(percentEncoded: false)])
        #expect(!FileManager.default.fileExists(atPath: cfg.path(percentEncoded: false)))
    }

    // A file the block was never in is not a file this changed, so repair does not report it.
    @Test("A file without the block is left as it is")
    func aFileWithoutTheBlockIsUntouched() throws {
        let work = try scratchDirectory("cfg")
        defer { try? FileManager.default.removeItem(at: work) }
        let cfg = work.appending(path: "steam.cfg")
        try Data("Other=2\n".utf8).write(to: cfg)

        #expect(try UpdateBlock.remove(from: [cfg]).isEmpty)
        #expect(try String(contentsOf: cfg, encoding: .utf8) == "Other=2\n")
    }

    // CRLF is one Character in Swift, so a String split on "\n" saw a single line and dropped
    // everything after the setting.
    @Test("CRLF files keep their other settings and their line endings")
    func crlfSurvives() throws {
        let work = try scratchDirectory("cfg")
        defer { try? FileManager.default.removeItem(at: work) }
        let cfg = work.appending(path: "steam.cfg")
        try Data("BootStrapperInhibitUpdateOnLaunch=disable\r\nOther=2\r\n".utf8).write(to: cfg)

        try UpdateBlock.write(to: [cfg])
        #expect(try Data(contentsOf: cfg)
            == Data("BootStrapperInhibitUpdateOnLaunch=enable\r\nOther=2\r\n".utf8))
        #expect(UpdateBlock.isPresent(at: [cfg]))

        try UpdateBlock.remove(from: [cfg])
        #expect(try Data(contentsOf: cfg) == Data("Other=2\r\n".utf8))
    }

    @Test("Adding the block to a CRLF file ends its line the same way", arguments: ["Other=2\r\n", "A=1\r\nOther=2"])
    func appendsWithCRLF(original: String) throws {
        let work = try scratchDirectory("cfg")
        defer { try? FileManager.default.removeItem(at: work) }
        let cfg = work.appending(path: "steam.cfg")
        try Data(original.utf8).write(to: cfg)

        try UpdateBlock.write(to: [cfg])

        let body = original.hasSuffix("\r\n") ? original : original + "\r\n"
        #expect(try Data(contentsOf: cfg) == Data((body + "BootStrapperInhibitUpdateOnLaunch=enable\r\n").utf8))
    }

    @Test("Bytes that are not UTF-8 survive blocking and unblocking")
    func nonUTF8Survives() throws {
        let work = try scratchDirectory("cfg")
        defer { try? FileManager.default.removeItem(at: work) }
        let cfg = work.appending(path: "steam.cfg")
        let original = Data("Path=Jo".utf8) + Data([0xE3]) + Data("o\n".utf8)
        try original.write(to: cfg)

        try UpdateBlock.write(to: [cfg])
        #expect(try Data(contentsOf: cfg) == original + Data("BootStrapperInhibitUpdateOnLaunch=enable\n".utf8))

        try UpdateBlock.remove(from: [cfg])
        #expect(try Data(contentsOf: cfg) == original)
    }

    // Two ways of not understanding the file: UTF-16 text and a path that cannot be read as a file.
    @Test("A file that cannot be understood is left alone, and blocking says so")
    func unreadableIsLeftAlone() throws {
        let work = try scratchDirectory("cfg")
        defer { try? FileManager.default.removeItem(at: work) }
        let wide = work.appending(path: "wide.cfg")
        let original = try #require("Other=2\n".data(using: .utf16))
        try original.write(to: wide)
        let folder = work.appending(path: "folder.cfg")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        for url in [wide, folder] {
            #expect(throws: StepFailure.self) { try UpdateBlock.write(to: [url]) }
            #expect(try UpdateBlock.remove(from: [url]).isEmpty)
        }

        #expect(try Data(contentsOf: wide) == original)
        #expect(FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
    }

    @Test("A read-only file is refused, not replaced")
    func readOnlyIsRefused() throws {
        let work = try scratchDirectory("cfg")
        defer { try? FileManager.default.removeItem(at: work) }
        let cfg = work.appending(path: "steam.cfg")
        let original = Data("BootStrapperInhibitUpdateOnLaunch=disable\nOther=2\n".utf8)
        try original.write(to: cfg)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: cfg.path(percentEncoded: false))

        #expect(throws: WriteRefused.self) { try UpdateBlock.write(to: [cfg]) }
        #expect(throws: WriteRefused.self) { try UpdateBlock.remove(from: [cfg]) }
        #expect(try Data(contentsOf: cfg) == original)
    }

    @Test("The shipped paths are the two the client actually reads")
    func shippedPathsAreTheClientPaths() {
        let paths = UpdateBlock.paths.map { $0.path(percentEncoded: false) }

        #expect(paths.count == 2)
        #expect(paths[0].hasSuffix("/Application Support/Steam/steam.cfg"))
        // Next to the client executable, not beside its bundle: that is where the
        // bootstrapper looks, and it was checked against the live install.
        #expect(paths[1].hasSuffix("/Steam.AppBundle/Steam/Contents/MacOS/steam.cfg"))
    }
}
