import Foundation

/// Resolve dot components without consulting the file system to infer a directory.
func szStandardizedFileURL(fromUserPath path: String,
                           relativeTo baseDirectory: URL? = nil,
                           directoryHint: URL.DirectoryHint = .inferFromPath) -> URL
{
    let expanded = path.hasPrefix("~") ? (path as NSString).expandingTildeInPath : path
    // A base without a trailing slash otherwise loses its last component, even for a directory symlink.
    let base = baseDirectory.map { URL(filePath: $0.path, directoryHint: .isDirectory) }
    return URL(filePath: expanded, directoryHint: directoryHint, relativeTo: base)
        .absoluteURL.standardized
}
