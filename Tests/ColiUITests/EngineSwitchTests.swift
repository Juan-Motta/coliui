import ColiUICore
import Foundation
import Testing
@testable import ColiUI

@MainActor
private final class SilentNotifier: Notifying {
    var onOpen: ((String) -> Void)?
    func requestAuthorization() {}
    func post(title: String, body: String, identifier: String) {}
}

/// Sockets that answer, changed by each test step.
private final class Sockets: @unchecked Sendable {
    private let lock = NSLock()
    private var _answering: Set<String> = []
    var answering: Set<String> {
        get { lock.withLock { _answering } }
        set { lock.withLock { _answering = newValue } }
    }
}

@MainActor
@Suite struct EngineSwitchTests {
    private let colima = "/Users/me/.colima/default/docker.sock"
    private let orb = "/Users/me/.orbstack/run/docker.sock"

    private func makeModel(engine: DetectedEngine, sockets: Sockets, choice: EngineChoice = .automatic,
                           relaunched: @escaping @MainActor () -> Void) -> AppModel {
        let name = "coliui.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let settings = AppSettings(defaults: defaults, loginItem: FakeLoginItem(isEnabled: false))
        settings.engine = choice
        let empty = DiskCategory(totalBytes: 0, reclaimableBytes: 0, reclaimableItems: [])
        let repository = FakeContainerRepository([])
        let runtime = FakeColimaRuntime([])
        return AppModel(
            containers: ContainersViewModel(repository: repository),
            colima: ColimaViewModel(runtime: runtime, profile: "default"),
            cleanup: CleanupViewModel(maintenance: FakeMaintenance(
                usage: DiskUsage(images: empty, containers: empty, volumes: empty, buildCache: empty))),
            profiles: ProfilesViewModel(runtime: runtime, activeProfile: "default"),
            images: ImagesViewModel(repository: FakeImageRepository(images: []), puller: FakeImagePuller(), containers: { [] }),
            volumes: VolumesViewModel(repository: FakeVolumeRepository(volumes: []), containers: { [] }),
            networks: NetworksViewModel(repository: FakeNetworkRepository(networks: []), containers: { [] }),
            settings: settings,
            notifier: SilentNotifier(),
            socketPath: engine.socketPath,
            engine: engine,
            engineProbe: { paths in sockets.answering.intersection(paths) },
            relaunch: relaunched,
            home: "/Users/me"
        )
    }

    @Test func noEngineAtLaunchAsksTheUserToChoose() {
        let model = makeModel(engine: .none, sockets: Sockets()) {}
        #expect(model.needsEngineChoice)
        #expect(!model.usesColima)
        let running = makeModel(engine: DetectedEngine(kind: .orbStack, socketPath: orb, isAnswering: true), sockets: Sockets()) {}
        #expect(!running.needsEngineChoice)
    }

    @Test func stoppingColimaWhileOrbStackRunsReopensOnOrbStack() async throws {
        let sockets = Sockets()
        sockets.answering = [colima, orb]
        var relaunches = 0
        let model = makeModel(engine: DetectedEngine(kind: .colima, socketPath: colima, isAnswering: true), sockets: sockets) {
            relaunches += 1
        }
        // Colima answers: stay, even though OrbStack runs too.
        await model.checkForEngineTakeover()
        #expect(model.switchingEngine == nil)

        // Colima stops. One miss can be a restart, so the first check waits.
        sockets.answering = [orb]
        await model.checkForEngineTakeover()
        #expect(model.switchingEngine == nil)
        await model.checkForEngineTakeover()
        #expect(model.switchingEngine == "OrbStack")
        #expect(model.settings.lastEngineSocket == orb)
        try await Task.sleep(for: .seconds(1.2))
        #expect(relaunches == 1)

        // Once switching, no second relaunch is scheduled.
        await model.checkForEngineTakeover()
        try await Task.sleep(for: .seconds(1.2))
        #expect(relaunches == 1)
    }

    @Test func anEngineStartingAfterNoneWasFoundReopensRightAway() async {
        let sockets = Sockets()
        let model = makeModel(engine: .none, sockets: sockets) {}
        await model.checkForEngineTakeover()
        #expect(model.switchingEngine == nil)
        sockets.answering = [orb]
        await model.checkForEngineTakeover()
        #expect(model.switchingEngine == "OrbStack")
    }

    @Test func reopenNowNamesTheEngineChosenInSettings() async throws {
        var relaunches = 0
        let model = makeModel(engine: DetectedEngine(kind: .colima, socketPath: colima, isAnswering: true), sockets: Sockets()) {
            relaunches += 1
        }
        model.settings.engine = .orbStack
        model.reopenForSettings()
        #expect(model.switchingEngine == "OrbStack")
        try await Task.sleep(for: .seconds(1.2))
        #expect(relaunches == 1)
    }
}
