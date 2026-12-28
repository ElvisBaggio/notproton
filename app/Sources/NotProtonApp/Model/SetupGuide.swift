// The one thing left to do before a Windows game runs, worked out from what was checked on
// disk. A step counts as done only when its result is there, never because its button was used.

import Foundation

struct SetupGuide: Equatable, Sendable {

    enum Step: Int, CaseIterable, Sendable {
        case steam = 1
        case permission
        case install
        case engine
        case open
        case game
    }

    enum Action: Equatable, Sendable {
        case getSteam
        case repairSteam
        case openPermissionSettings
        case install
        case setUpEngine(replacing: Bool)
        case addEngine
        case openSteam
        case showSteamLog

        var label: String {
            switch self {
            case .getSteam: "Get Steam"
            case .repairSteam: "Repair Steam"
            case .openPermissionSettings: Remedy.settingsButton
            case .install: "Install"
            case .setUpEngine(let replacing): replacing ? "Repair" : "Set Up"
            case .addEngine: "Add Sikarugir\u{2026}"
            case .openSteam: "Open Steam"
            case .showSteamLog: "Show Log"
            }
        }
    }

    // nil once every step has been verified.
    let step: Step?
    let title: String
    let message: String
    var action: Action?
    // Something is wrong, rather than simply not done yet.
    var isProblem = false

    var progress: String? { step.map { "Step \($0.rawValue) of \(Step.allCases.count)" } }

    static func next(_ snapshot: StatusSnapshot, engine: SikarugirRow, permissionRefused: Bool) -> SetupGuide {
        steam(snapshot)
            ?? permission(permissionRefused)
            ?? install(snapshot)
            ?? self.engine(engine, payload: snapshot.payload)
            ?? open(snapshot)
            ?? game(snapshot)
            ?? SetupGuide(step: nil, title: "Ready to play",
                          message: "NotProton is installed and a Windows game has been started with it.")
    }

    private static func steam(_ snapshot: StatusSnapshot) -> SetupGuide? {
        switch snapshot.steam {
        case .steamMissing:
            return SetupGuide(step: .steam, title: "Install Steam",
                              message: "Put Steam in the Applications folder, open it once and sign in.",
                              action: .getSteam)
        case .foreign:
            return SetupGuide(step: .steam, title: "Repair Steam",
                              message: "Steam carries a library NotProton did not install. Restore Steam first.",
                              action: .repairSteam, isProblem: true)
        default: break
        }
        guard let build = snapshot.unsupportedSteamBuild else { return nil }
        return SetupGuide(
            step: .steam, title: "Wait for a NotProton update",
            message: "Steam build \(build) is not supported yet: games will not reach Steam, and installing again will not help. "
                + "If Steam is still open and working, leave it open: the new build is applied on its next start.",
            isProblem: true)
    }

    private static func permission(_ refused: Bool) -> SetupGuide? {
        guard refused else { return nil }
        return SetupGuide(
            step: .permission, title: "Allow NotProton to change Steam",
            message: "macOS refused the change. In App Management, turn on NotProton Sikarugir. If it is already on, macOS is still "
                + "remembering an older copy: select it, remove it with \u{2212}, add it again with + from the "
                + "Applications folder, then quit and reopen NotProton.",
            action: .openPermissionSettings, isProblem: true)
    }

    private static func install(_ snapshot: StatusSnapshot) -> SetupGuide? {
        switch snapshot.installContent {
        case .newerInstalled:
            return SetupGuide(step: .install, title: "Open the newer NotProton app",
                              message: "A newer build is installed in Steam. This copy cannot change it.",
                              isProblem: true)
        case .unavailable(let reason):
            return SetupGuide(step: .install, title: "Installed files could not be checked",
                              message: reason, isProblem: true)
        case .unchecked, .current, .update, .repair, .unrecorded: break
        }
        let deployed = if case .installed = snapshot.steam { true } else { false }
        // A patched engine file that is missing is repaired by the engine step.
        let missing = snapshot.payload.missing.contains { $0.origin != .patched }
            || !snapshot.payload.overlayShimPresent || !snapshot.payload.iconmakerPresent
            || !snapshot.payload.appinfoPresent || snapshot.payload.signatureDatabase == nil
        guard !deployed || snapshot.installContent != .current || missing else { return nil }
        return SetupGuide(step: .install, title: "Install NotProton into Steam",
                          message: "Steam is closed for you if it is open. Quit any running game first.",
                          action: .install)
    }

    private static func engine(_ row: SikarugirRow, payload: PayloadState) -> SetupGuide? {
        let broken = row.copy == .unpatched || row.copy == .damaged
            || (row.copy == .ready && !payload.missing(origin: .patched).isEmpty)
        guard row.copy != .ready || broken else { return nil }
        guard row.canSetUp else {
            return SetupGuide(
                step: .engine, title: "Add Sikarugir 11.0",
                message: "In Sikarugir Creator, make an app with the engine WS12WineSikarugir11.0, then select it here. "
                    + "Nothing has to be installed inside it.",
                action: .addEngine, isProblem: broken)
        }
        return SetupGuide(
            step: .engine, title: broken ? "Repair the Sikarugir copy" : "Set up Sikarugir",
            message: broken ? "NotProton's copy of the engine is incomplete, so games will not start."
                : "NotProton copies the engine and leaves your Sikarugir app as it is.",
            action: .setUpEngine(replacing: broken), isProblem: broken)
    }

    private static func open(_ snapshot: StatusSnapshot) -> SetupGuide? {
        switch snapshot.client {
        case .loaded: return nil
        case .notRunning:
            // Closed after it has all worked is a finished setup, not a missing step.
            guard !snapshot.gameStarted else { return nil }
            return SetupGuide(step: .open, title: "Open Steam",
                              message: "NotProton then checks that Steam loaded it.", action: .openSteam)
        case .starting:
            return SetupGuide(step: .open, title: "Waiting for Steam",
                              message: "Steam is starting. Sign in if it asks.")
        case .needsRestart:
            return SetupGuide(step: .open, title: "Quit Steam and open it again",
                              message: "Steam was started before this setup, so it is not using it yet.")
        case .incomplete(let reason):
            return SetupGuide(step: .open, title: "Steam did not load NotProton completely",
                              message: reason, action: .showSteamLog, isProblem: true)
        }
    }

    private static func game(_ snapshot: StatusSnapshot) -> SetupGuide? {
        guard !snapshot.gameStarted else { return nil }
        return SetupGuide(
            step: .game, title: "Choose NotProton in a game",
            message: "In Steam, open the game's Properties > Compatibility and select \(SikarugirRow.title). "
                + "Then install the game and play it. If Steam does not let you install it, select the tool again.")
    }
}

extension SetupGuide {
    // A game's run log written after the last change to the installation.
    static func gameStarted(since installed: Date?, libraries: [SteamLibrary] = PrefixStore.libraries()) -> Bool {
        guard let installed else { return false }
        return PrefixStore.all(libraries: libraries).contains {
            guard let ran = modified($0.root.appending(path: "notproton-run.log")) else { return false }
            return ran > installed
        }
    }

    static func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)))?[.modificationDate] as? Date
    }
}
