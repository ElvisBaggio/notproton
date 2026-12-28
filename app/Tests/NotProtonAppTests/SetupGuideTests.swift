import Foundation
import Testing

@testable import NotProtonApp

@Suite("Setup guide")
struct SetupGuideTests {

    private static let payload = PayloadState(
        expected: 0, present: 0, missing: [], overlayShimPresent: true, iconmakerPresent: true,
        appinfoPresent: true, signatureDatabase: "fixture", legacyCompatPresent: 0,
        legacyCompatExpected: 0, manifestProblem: nil)

    private static let source = SikarugirInstall(
        root: URL(filePath: "/Applications/S.app/Contents/SharedSupport/wine"), build: SupportedRunners.sikarugir)

    private static let ready = SikarugirRow(install: source, copy: .ready)

    // Everything verified, so each test breaks one thing and sees that step come up.
    private func snapshot(_ change: (inout StatusSnapshot) -> Void = { _ in }) -> StatusSnapshot {
        var snapshot = StatusSnapshot(
            steam: .installed(version: "1"), steamRunning: true, updateBlocked: false,
            runner: .ready(builds: ["sikarugir-11.0-r0"]), payload: Self.payload, installContent: .current,
            client: .loaded, gameStarted: true)
        change(&snapshot)
        return snapshot
    }

    private func next(
        _ snapshot: StatusSnapshot, engine: SikarugirRow = ready, refused: Bool = false
    ) -> SetupGuide {
        SetupGuide.next(snapshot, engine: engine, permissionRefused: refused)
    }

    @Test("Nothing is next once everything has been verified")
    func complete() {
        #expect(next(snapshot()).step == nil)
        #expect(next(snapshot()).progress == nil)
    }

    @Test("Steam comes first, and an unsupported build offers nothing that would fail")
    func steam() {
        #expect(next(snapshot { $0.steam = .steamMissing }).action == .getSteam)
        #expect(next(snapshot { $0.steam = .foreign(insert: "x") }).action == .repairSteam)

        let unsupported = next(snapshot { $0.steam = .notInstalled; $0.unsupportedSteamBuild = 42 })
        #expect(unsupported.step == .steam)
        #expect(unsupported.action == nil)
        #expect(unsupported.message.contains("42"))
    }

    // Turning the switch off and on does nothing for an entry that belongs to an older build.
    @Test("A refused write explains removing and adding the app again")
    func permission() {
        let guide = next(snapshot { $0.steam = .notInstalled }, refused: true)
        #expect(guide.step == .permission)
        #expect(guide.action == .openPermissionSettings)
        #expect(guide.message.contains("remove it"))
    }

    @Test("Install is next until its files are verified")
    func install() {
        #expect(next(snapshot { $0.steam = .notInstalled }).action == .install)
        #expect(next(snapshot { $0.steam = .outdated(deployed: "1", bundled: "2") }).action == .install)
        #expect(next(snapshot { $0.installContent = .repair(["run"]) }).action == .install)
        #expect(next(snapshot { $0.payload.overlayShimPresent = false }).action == .install)

        let newer = next(snapshot { $0.installContent = .newerInstalled })
        #expect(newer.step == .install)
        #expect(newer.action == nil)
    }

    // Setting up the engine reads the bridge that Install puts in place.
    @Test("Install comes before the engine")
    func installPrecedesEngine() {
        let none = SikarugirRow(install: Self.source, copy: .none)
        #expect(next(snapshot { $0.steam = .notInstalled }, engine: none).step == .install)
    }

    @Test("An installed NotProton without an engine is not finished")
    func engine() {
        #expect(next(snapshot(), engine: SikarugirRow(install: Self.source, copy: .none)).action
            == .setUpEngine(replacing: false))
        #expect(next(snapshot(), engine: SikarugirRow(install: nil, copy: .none)).action == .addEngine)
        #expect(next(snapshot(), engine: SikarugirRow(install: Self.source, copy: .damaged)).action
            == .setUpEngine(replacing: true))

        let patched = PayloadEntry(origin: .patched, path: "wine/x/ntdll.dll")
        #expect(next(snapshot { $0.payload.missing = [patched] }).step == .engine)
    }

    @Test("Steam has to have loaded NotProton, not only be running")
    func open() {
        #expect(next(snapshot { $0.client = .needsRestart }).step == .open)
        #expect(next(snapshot { $0.client = .starting }).step == .open)
        #expect(next(snapshot { $0.client = .incomplete("7/9") }).isProblem)
        #expect(next(snapshot { $0.client = .notRunning; $0.gameStarted = false }).action == .openSteam)
        #expect(next(snapshot { $0.client = .notRunning }).step == nil, "closing Steam undid a finished setup")
    }

    @Test("The last step waits for a game to have been started")
    func game() {
        #expect(next(snapshot { $0.gameStarted = false }).step == .game)
    }

    @Test("Only a run after the installation counts")
    func gameStartedSinceInstall() throws {
        let root = try scratchDirectory("guide")
        defer { try? FileManager.default.removeItem(at: root) }
        let library = SteamLibrary(root: root)
        let game = library.compatdata.appending(path: "480")
        try FileManager.default.createDirectory(at: game.appending(path: "pfx"), withIntermediateDirectories: true)
        let log = game.appending(path: "notproton-run.log")
        #expect(!SetupGuide.gameStarted(since: .distantPast, libraries: [library]))

        try Data().write(to: log)
        let ran = try #require(SetupGuide.modified(log))
        #expect(SetupGuide.gameStarted(since: ran.addingTimeInterval(-10), libraries: [library]))
        #expect(!SetupGuide.gameStarted(since: ran.addingTimeInterval(10), libraries: [library]))
        #expect(!SetupGuide.gameStarted(since: nil, libraries: [library]))
    }

    @MainActor
    @Test("Install is not offered for a Steam build without a profile")
    func unsupportedBuildDisablesInstall() {
        let status = SystemStatus()
        status.snapshot = snapshot { $0.steam = .notInstalled }
        #expect(status.canInstallIntoSteam)

        status.snapshot?.unsupportedSteamBuild = 42
        #expect(!status.canInstallIntoSteam)
        #expect(status.canInstall, "the engine can still be set up")
    }
}

@Suite("Client load")
struct ClientLoadTests {

    private func start(_ pid: Int, at time: String = "2026-12-28 15:12:00") -> String {
        "\(time) [notproton] info np_init: loaded into steam_osx (pid \(pid)) version 1.1.1\n"
    }

    private func hooks(_ client: String = "9/9", _ interface: String? = "2/2") -> String {
        "2026-12-28 15:12:05 [notproton] info hooks: \(client) installed\n"
            + (interface.map { "2026-12-28 15:12:06 [notproton] info hooks: steamui \($0) installed\n" } ?? "")
    }

    private func read(_ log: String, pids: Set<Int32> = [7], changed: Date? = nil) -> ClientLoad {
        ClientLoad.read(log: log, pids: pids, toolsChanged: changed)
    }

    @Test("Every hook in both modules counts as loaded")
    func loaded() {
        #expect(read(start(7) + hooks()) == .loaded)
    }

    @Test("One module alone is still starting")
    func starting() {
        #expect(read(start(7)) == .starting)
        #expect(read(start(7) + hooks("9/9", nil)) == .starting)
    }

    @Test("A Steam the dylib never reported from needs a restart")
    func notInjected() {
        #expect(read("") == .needsRestart)
        #expect(read(start(6) + hooks()) == .needsRestart)
        #expect(read(start(6) + hooks(), pids: []) == .notRunning)
    }

    @Test("An earlier launch does not vouch for this one")
    func earlierLaunchIsIgnored() {
        #expect(read(start(6) + hooks() + start(7)) == .starting)
        #expect(read(start(6) + hooks("7/9") + start(7) + hooks()) == .loaded)
    }

    @Test("A partial or refused load is reported with its reason")
    func incomplete() {
        #expect(read(start(7) + hooks("7/9")) == .incomplete("hooks: 7/9 installed"))
        let refused = "2026-12-28 15:12:05 [notproton] error install_thread: 12/16 signatures resolved, installing nothing\n"
        #expect(read(start(7) + refused)
            == .incomplete("install_thread: 12/16 signatures resolved, installing nothing"))
    }

    // Steam reads the tool list once, when it starts.
    @Test("A Steam started before the tool list changed needs a restart")
    func olderThanTheTools() throws {
        let started = try #require(Calendar.current.date(from: DateComponents(
            year: 2026, month: 12, day: 28, hour: 15, minute: 12)))
        let log = start(7) + hooks()
        #expect(read(log, changed: started.addingTimeInterval(60)) == .needsRestart)
        #expect(read(log, changed: started.addingTimeInterval(-60)) == .loaded)
    }
}
