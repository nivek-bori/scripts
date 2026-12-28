import Foundation

struct ApplicationMetadata {
    let identity: ProcessIdentity?
    let bundleID: String?
}

struct ApplicationSnapshot {
    var processes: [ManagedProcess] = []
    var runningBundles: Set<String> = []
}

struct ApplicationMetadataCache {
    private var entries: [NSObject: ApplicationMetadata] = [:]

    mutating func clear() {
        entries.removeAll()
    }

    mutating func invalidate(_ owner: NSObject) {
        entries.removeValue(forKey: owner)
    }

    mutating func observe<App: NSObject>(_ apps: [App], isTerminated: (App) -> Bool,
                                       needsIdentity: (String) -> Bool,
                                       loadIdentity: (App) -> ProcessIdentity?,
                                       loadBundleID: (App) -> String?) -> ApplicationSnapshot {
        var current: [NSObject: ApplicationMetadata] = [:]
        var snapshot = ApplicationSnapshot()
        for app in apps {
            guard !isTerminated(app) else { continue }
            let previous = entries[app]
            let bundleID = previous?.bundleID ?? loadBundleID(app)
            let identity = bundleID.map { needsIdentity($0) } == true ? previous?.identity ?? loadIdentity(app) : nil
            let metadata = ApplicationMetadata(identity: identity, bundleID: bundleID)
            current[app] = metadata
            if let bundleID = metadata.bundleID {
                snapshot.runningBundles.insert(bundleID)
                if let identity = metadata.identity {
                    snapshot.processes.append(ManagedProcess(identity: identity, bundleID: bundleID))
                }
            }
        }
        entries = current
        return snapshot
    }
}
