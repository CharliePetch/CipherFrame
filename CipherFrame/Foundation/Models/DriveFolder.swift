import Foundation

struct DriveFolder: Identifiable, Hashable {
    /// The full path from root, e.g., "Photos/Wedding/Ceremony"
    let fullPath: String

    /// Display name: the last path component, e.g., "Ceremony"
    let name: String

    /// Count of all files in this folder and all subfolders
    let fileCount: Int

    var id: String { fullPath }

    init(fullPath: String, fileCount: Int) {
        self.fullPath = fullPath
        self.name = fullPath.components(separatedBy: "/").last ?? fullPath
        self.fileCount = fileCount
    }
}
