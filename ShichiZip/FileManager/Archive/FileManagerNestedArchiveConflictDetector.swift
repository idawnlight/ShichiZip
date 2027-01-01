import Foundation

struct FileManagerNestedArchiveIdentity: Hashable {
    struct Entry: Hashable {
        let archiveIndex: Int
        let path: String
        let isDirectory: Bool
    }

    let topLevelArchiveURL: URL
    let entryLineage: [Entry]
    let displayPath: String

    init(topLevelArchiveURL: URL,
         entryLineage: [Entry],
         displayPath: String)
    {
        self.topLevelArchiveURL = topLevelArchiveURL.standardizedFileURL
        self.entryLineage = entryLineage
        self.displayPath = NSString(string: displayPath).standardizingPath
    }

    static func root(topLevelArchiveURL: URL) -> Self {
        Self(topLevelArchiveURL: topLevelArchiveURL,
             entryLineage: [],
             displayPath: topLevelArchiveURL.path)
    }

    var isRoot: Bool {
        entryLineage.isEmpty
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.topLevelArchiveURL == rhs.topLevelArchiveURL
            && lhs.entryLineage == rhs.entryLineage
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(topLevelArchiveURL)
        hasher.combine(entryLineage)
    }
}

struct FileManagerNestedArchiveOpenSnapshot {
    let archiveIdentifier: ObjectIdentifier
    let identity: FileManagerNestedArchiveIdentity?
    private let checkDirty: () -> Bool

    init(archiveIdentifier: ObjectIdentifier,
         identity: FileManagerNestedArchiveIdentity?,
         isDirty: @escaping @autoclosure () -> Bool)
    {
        self.archiveIdentifier = archiveIdentifier
        self.identity = identity
        checkDirty = isDirty
    }

    /// Fingerprints require filesystem access; menu validation only needs identity.
    var isDirty: Bool { checkDirty() }
}

enum FileManagerNestedArchiveConflictDetector {
    static func hasConflictingOpenInstance(for identity: FileManagerNestedArchiveIdentity,
                                           in snapshots: [FileManagerNestedArchiveOpenSnapshot]) -> Bool
    {
        var firstMatch: ObjectIdentifier?
        for snapshot in snapshots where matches(snapshot.identity,
                                                target: identity)
        {
            if identity.isRoot { return true }
            if let firstMatch, firstMatch != snapshot.archiveIdentifier { return true }
            firstMatch = snapshot.archiveIdentifier
        }

        return false
    }

    static func hasDirtyOpenInstance(for identity: FileManagerNestedArchiveIdentity,
                                     in snapshots: [FileManagerNestedArchiveOpenSnapshot]) -> Bool
    {
        snapshots.contains { matches($0.identity, target: identity) && $0.isDirty }
    }

    private static func matches(_ candidate: FileManagerNestedArchiveIdentity?,
                                target: FileManagerNestedArchiveIdentity) -> Bool
    {
        guard let candidate else { return false }
        if target.isRoot {
            return candidate.topLevelArchiveURL == target.topLevelArchiveURL
        }
        return candidate == target
    }
}
