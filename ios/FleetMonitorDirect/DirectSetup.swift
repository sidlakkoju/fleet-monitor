import AppKit
import CryptoKit
import ServiceManagement

extension ComputerSetup {
    static func bundled(model: FleetModel) -> ComputerSetup? {
        let bundle = Bundle.main.bundleURL
        let folder = bundle.appending(path: BundledAgent.folder)
        let name = try? FileManager.default.contentsOfDirectory(atPath: folder.path).first { $0.hasSuffix(".plist") }
        guard let name, let plist = try? Data(contentsOf: folder.appending(path: name)),
              let agent = BundledAgent(plist: plist, named: name, in: bundle)
        else { return nil }
        return ComputerSetup(agent: agent, service: LaunchdService(agent: agent, plist: plist), helper: DirectHelper(), model: model)
    }
}

extension BundledAgent: SetupAgent {
    private static let limit = 60.0

    func run(_ action: SetupAction) async throws -> SetupStatus {
        let process = Process()
        process.executableURL = program
        process.arguments = arguments(for: action)
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        let data: Data = try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try process.run()
                    let watchdog = DispatchWorkItem { process.terminate() }
                    DispatchQueue.global().asyncAfter(deadline: .now() + Self.limit, execute: watchdog)
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    watchdog.cancel()
                    done.resume(returning: data)
                } catch {
                    done.resume(throwing: SetupProblem(text: "The agent inside Fleety could not be started."))
                }
            }
        }
        do { return try JSONDecoder().decode(SetupStatus.self, from: data) } catch {
            throw SetupProblem(text: "The agent inside Fleety gave no answer.")
        }
    }
}

struct LaunchdService: SetupService {
    var agent: BundledAgent
    var plist: Data

    private var service: SMAppService { .agent(plistName: agent.plistName) }

    @concurrent
    func state() async -> ServiceState {
        switch service.status {
        case .enabled: .on
        case .requiresApproval: .needsApproval
        case .notRegistered, .notFound: .off
        @unknown default: .off
        }
    }

    @concurrent
    func register() async throws { try service.register() }

    @concurrent
    func unregister() async throws { try await service.unregister() }

    @concurrent
    func fingerprint() async -> String? {
        guard let program = try? Data(contentsOf: agent.program, options: .mappedIfSafe) else { return nil }
        var hash = SHA256()
        hash.update(data: program)
        hash.update(data: plist)
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

struct DirectHelper: SetupHelper {
    let isInstalled = SetupState.isInstalled(Bundle.main.bundleURL, home: .homeDirectory)

    func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }

    func getTailscale() { NSWorkspace.shared.open(URL(string: "https://tailscale.com/download/mac")!) }

    func openTailscale() {
        let app = ["io.tailscale.ipn.macsys", "io.tailscale.ipn.macos"].lazy
            .compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
        guard let app else { return getTailscale() }
        NSWorkspace.shared.openApplication(at: app, configuration: .init())
    }

    func moveToApplications() async throws {
        let id = Bundle.main.bundleIdentifier ?? ""
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0 != .current }.compactMap { $0.bundleURL?.resolvingSymlinksInPath().path }
        let app = try await AppMover(app: Bundle.main.bundleURL, id: id, running: Set(running)).move()
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true
        options.arguments = ["-" + ComputerSetup.Key.shows, "YES"]
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: options)
    }

    func quit() async {
        for _ in 0..<40 where NSApp.windows.contains(where: { $0.attachedSheet != nil }) { try? await Task.sleep(for: .milliseconds(50)) }
        NSApp.terminate(nil)
    }
}
