import Foundation

/// Business settings only. Domain migration belongs to SZSharedUserDefaults.
/// Foundation's live store is thread-safe; memory stores own immutable plist values.
final class PreferencesStore: NSObject, @unchecked Sendable {
    private let live: UserDefaults?
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    init(userDefaults: UserDefaults? = nil) {
        live = userDefaults
    }

    @objc var inMemory: Bool { live == nil }

    @objc func object(forKey key: String) -> Any? {
        if let live { return live.object(forKey: key) }
        return lock.withLock { values[key] }
    }

    @objc(setObject:forKey:)
    func set(_ value: Any?, forKey key: String) {
        if let live { return live.set(value, forKey: key) }
        // An empty option set makes nested Foundation containers immutable too.
        let copy = value.map {
            CFPropertyListCreateDeepCopy(nil, $0 as CFPropertyList, CFPropertyListMutabilityOptions().rawValue) ?? ($0 as AnyObject)
        }
        lock.withLock { values[key] = copy }
    }

    func removeObject(forKey key: String) {
        set(nil, forKey: key)
    }

    func keys(withPrefix prefix: String) -> [String] {
        if let live { return live.dictionaryRepresentation().keys.filter { $0.hasPrefix(prefix) } }
        return lock.withLock { values.keys.filter { $0.hasPrefix(prefix) } }
    }

    @objc func string(forKey key: String) -> String? {
        if let live { return live.string(forKey: key) }
        let value = object(forKey: key)
        return value as? String ?? (value as? NSNumber)?.stringValue
    }

    @objc func bool(forKey key: String) -> Bool {
        if let live { return live.bool(forKey: key) }
        let value = object(forKey: key)
        return (value as? NSNumber)?.boolValue ?? (value as? NSString)?.boolValue ?? false
    }

    @objc func integer(forKey key: String) -> Int {
        if let live { return live.integer(forKey: key) }
        let value = object(forKey: key)
        return (value as? NSNumber)?.intValue ?? (value as? NSString)?.integerValue ?? 0
    }

    func double(forKey key: String) -> Double {
        if let live { return live.double(forKey: key) }
        let value = object(forKey: key)
        return (value as? NSNumber)?.doubleValue ?? (value as? NSString)?.doubleValue ?? 0
    }

    func data(forKey key: String) -> Data? {
        object(forKey: key) as? Data
    }

    func stringArray(forKey key: String) -> [String]? {
        object(forKey: key) as? [String]
    }

    func dictionary(forKey key: String) -> [String: Any]? {
        object(forKey: key) as? [String: Any]
    }
}
