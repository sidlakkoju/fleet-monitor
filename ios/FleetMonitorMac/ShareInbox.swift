import Foundation

struct ShareInbox {
    var folder: URL

    static let checkEvery = Duration.seconds(2)

    static func atLaunch() -> ShareInbox? {
        #if DEBUG
        if let path = DebugLaunch.current.inbox { return ShareInbox(folder: URL(filePath: path)) }
        if DebugLaunch.current.setup != nil { return nil }
        #endif
        #if DIRECT
        return ShareInbox(folder: .homeDirectory.appending(path: ".config/fleet-monitor/inbox"))
        #else
        return nil
        #endif
    }

    func open() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    func take(now: Date = .now) -> PairingLink? {
        struct Offer: Decodable {
            var link: String
            var expires: Double
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), (try? FileManager.default.removeItem(at: file)) != nil else { continue }
            if let offer = try? JSONDecoder().decode(Offer.self, from: data), offer.expires > now.timeIntervalSince1970,
               let link = try? PairingLink(offer.link) { return link }
        }
        return nil
    }
}

extension FleetModel {
    func watch(_ inbox: ShareInbox) async {
        while !Task.isCancelled {
            inbox.open()
            if sheet == nil, let link = inbox.take() { receive(link) }
            try? await Task.sleep(for: ShareInbox.checkEvery)
        }
    }
}
