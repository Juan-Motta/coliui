import ColiUICore
import Foundation
import Testing
@testable import ColiUI

final class FakeLoginItem: LoginItem, @unchecked Sendable {
    var isEnabled: Bool
    var error: Error?
    private(set) var calls: [Bool] = []

    init(isEnabled: Bool) { self.isEnabled = isEnabled }

    func setEnabled(_ enabled: Bool) throws {
        calls.append(enabled)
        if let error { throw error }
        isEnabled = enabled
    }
}

private func freshDefaults() -> UserDefaults {
    let name = "coliui.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@MainActor
@Suite struct AppSettingsTests {
    @Test func defaultsMatchTheDesign() {
        let settings = AppSettings(defaults: freshDefaults(), loginItem: FakeLoginItem(isEnabled: false))
        #expect(settings.startColimaOnOpen)
        #expect(!settings.showInDock)
        #expect(settings.defaultProfile == "default")
        #expect(settings.socketPath == "")
        #expect(settings.statsInterval == .twoSeconds)
        #expect(settings.theme == .system)
        #expect(settings.notifications == [.containerCrashed, .restartLoop, .colimaStopped, .diskAlmostFull])
        #expect(!settings.launchAtLogin)
    }

    @Test func persistsChanges() {
        let defaults = freshDefaults()
        let settings = AppSettings(defaults: defaults, loginItem: FakeLoginItem(isEnabled: false))
        settings.startColimaOnOpen = false
        settings.showInDock = true
        settings.defaultProfile = "work"
        settings.socketPath = "~/custom.sock"
        settings.statsInterval = .off
        settings.theme = .dark
        settings.setNotification(.pullFinished, enabled: true)
        settings.setNotification(.restartLoop, enabled: false)

        let reloaded = AppSettings(defaults: defaults, loginItem: FakeLoginItem(isEnabled: false))
        #expect(!reloaded.startColimaOnOpen)
        #expect(reloaded.showInDock)
        #expect(reloaded.defaultProfile == "work")
        #expect(reloaded.socketPath == "~/custom.sock")
        #expect(reloaded.statsInterval == .off)
        #expect(reloaded.theme == .dark)
        #expect(reloaded.notifications == [.containerCrashed, .colimaStopped, .diskAlmostFull, .pullFinished])
    }

    @Test func launchAtLoginGoesThroughTheLoginItem() {
        let item = FakeLoginItem(isEnabled: false)
        let settings = AppSettings(defaults: freshDefaults(), loginItem: item)
        settings.launchAtLogin = true
        #expect(item.calls == [true])
        #expect(settings.launchAtLogin)
        #expect(settings.loginItemError == nil)
    }

    @Test func launchAtLoginFailureRevertsAndExplains() {
        let item = FakeLoginItem(isEnabled: false)
        item.error = CocoaError(.featureUnsupported)
        let settings = AppSettings(defaults: freshDefaults(), loginItem: item)
        settings.launchAtLogin = true
        #expect(!settings.launchAtLogin)
        #expect(settings.loginItemError != nil)
    }

    @Test func anEmptyCustomSocketFallsBackToDetection() {
        let settings = AppSettings(defaults: freshDefaults(), loginItem: FakeLoginItem(isEnabled: false))
        settings.engine = .custom
        settings.socketPath = "  "
        #expect(settings.resolvedEngine(environment: [:], home: "/Users/me") { _ in false } == .none)
    }

    @Test func automaticRemembersTheEngineItLastConnectedTo() {
        let defaults = freshDefaults()
        let settings = AppSettings(defaults: defaults, loginItem: FakeLoginItem(isEnabled: false))
        #expect(settings.lastEngineSocket == nil)
        settings.lastEngineSocket = "/Users/me/.orbstack/run/docker.sock"
        let reopened = AppSettings(defaults: defaults, loginItem: FakeLoginItem(isEnabled: false))
        #expect(reopened.lastEngineSocket == "/Users/me/.orbstack/run/docker.sock")
        #expect(reopened.resolvedEngine(environment: [:], home: "/Users/me") { _ in true }.kind == .orbStack)
    }

    @Test func aCustomSocketExpandsTheHomeFolder() {
        let settings = AppSettings(defaults: freshDefaults(), loginItem: FakeLoginItem(isEnabled: false))
        settings.engine = .custom
        settings.socketPath = "  ~/run/docker.sock "
        #expect(settings.resolvedEngine(environment: [:], home: "/Users/me") { _ in true }
                == DetectedEngine(kind: .other, socketPath: "/Users/me/run/docker.sock", isAnswering: true))
    }

    @Test func automaticFollowsTheProfileAndFixedChoicesUseTheirSocket() {
        let settings = AppSettings(defaults: freshDefaults(), loginItem: FakeLoginItem(isEnabled: false))
        #expect(settings.engine == .automatic)
        settings.defaultProfile = "work"
        #expect(settings.resolvedEngine(environment: [:], home: "/Users/me") { _ in true }.socketPath
                == "/Users/me/.colima/work/docker.sock")
        settings.engine = .orbStack
        #expect(settings.resolvedEngine(environment: [:], home: "/Users/me") { _ in false }
                == DetectedEngine(kind: .orbStack, socketPath: "/Users/me/.orbstack/run/docker.sock", isAnswering: false))
    }

    @Test func aSocketSavedBeforeEnginesBecomesCustomAndTheChoiceIsSaved() {
        let defaults = freshDefaults()
        defaults.set("/Users/me/run/docker.sock", forKey: "socketPath")
        #expect(AppSettings(defaults: defaults, loginItem: FakeLoginItem(isEnabled: false)).engine == .custom)

        // A saved Colima socket keeps Colima's controls even before the engine answers.
        let colima = freshDefaults()
        colima.set("~/.colima/work/docker.sock", forKey: "socketPath")
        #expect(AppSettings(defaults: colima, loginItem: FakeLoginItem(isEnabled: false))
            .resolvedEngine(environment: [:], home: "/Users/me") { _ in false }
            == DetectedEngine(kind: .colima, socketPath: "/Users/me/.colima/work/docker.sock", isAnswering: false))

        let saved = freshDefaults()
        AppSettings(defaults: saved, loginItem: FakeLoginItem(isEnabled: false)).engine = .dockerDesktop
        #expect(AppSettings(defaults: saved, loginItem: FakeLoginItem(isEnabled: false)).engine == .dockerDesktop)
    }

    @Test func statsIntervals() {
        #expect(StatsInterval.twoSeconds.duration == .seconds(2))
        #expect(StatsInterval.fiveSeconds.duration == .seconds(5))
        #expect(StatsInterval.off.duration == nil)
    }
}

@MainActor
@Suite struct StartColimaOnOpenTests {
    private static func instance(_ name: String, _ status: ColimaStatus) -> ColimaInstance {
        ColimaInstance(name: name, status: status, arch: "aarch64", cpus: 2, memoryBytes: 2 << 30, diskBytes: 60 << 30, runtime: "docker")
    }

    @Test func startsTheProfileWhenStopped() async {
        let runtime = FakeColimaRuntime([Self.instance("default", .stopped)])
        let model = ColimaViewModel(runtime: runtime, profile: "default")
        await model.refresh()
        await model.startIfStopped()
        #expect(runtime.commands == ["start default"])
    }

    @Test func leavesARunningProfileAlone() async {
        let runtime = FakeColimaRuntime([Self.instance("default", .running)])
        let model = ColimaViewModel(runtime: runtime, profile: "default")
        await model.refresh()
        await model.startIfStopped()
        #expect(runtime.commands.isEmpty)
    }

    /// `colima start` would create a brand-new VM for a missing profile.
    @Test func neverCreatesAMissingProfile() async {
        let runtime = FakeColimaRuntime([Self.instance("work", .stopped)])
        let model = ColimaViewModel(runtime: runtime, profile: "default")
        await model.refresh()
        await model.startIfStopped()
        #expect(runtime.commands.isEmpty)
    }
}

@MainActor
@Suite struct ColimaUsageHistoryTests {
    private static func instance(_ status: ColimaStatus) -> ColimaInstance {
        ColimaInstance(name: "default", status: status, arch: "aarch64", cpus: 4, memoryBytes: 4 << 30, diskBytes: 100 << 30, runtime: "docker")
    }

    @Test func keepsTheLast24SamplesAndClearsThemWhenTheVMStops() async {
        let runtime = FakeColimaRuntime([Self.instance(.running)])
        runtime.usage = ColimaResourceUsage(cpuPercent: 50, memoryUsedBytes: 1 << 30, memoryTotalBytes: 4 << 30,
                                            diskUsedBytes: 20 << 30, diskTotalBytes: 100 << 30)
        let colima = ColimaViewModel(runtime: runtime, profile: "default")
        await colima.refresh()
        for _ in 0..<30 { await colima.refreshResourceUsage() }
        #expect(colima.cpuHistory.count == 24)
        #expect(colima.cpuHistory.last == 0.5)
        #expect(colima.memoryHistory.last == 0.25)

        // Stopped: no usage, and an old curve doesn't come back on the next start.
        runtime.instancesResult = [Self.instance(.stopped)]
        await colima.refresh()
        await colima.refreshResourceUsage()
        #expect(colima.resourceUsage == nil)
        #expect(colima.cpuHistory.isEmpty)
        #expect(colima.memoryHistory.isEmpty)
    }
}
