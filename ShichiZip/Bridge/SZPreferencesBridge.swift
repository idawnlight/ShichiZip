import Foundation

extension PreferencesStore: SZPreferences {}

/// Linked into the app and preview, not the standalone Quick Action framework.
@_cdecl("SZSharedPreferences")
func sharedBridgePreferences() -> any SZPreferences {
    SZSharedUserDefaults.defaults
}
