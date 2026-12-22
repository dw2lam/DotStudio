//  Stubs.swift — what App/Installer.swift names from the rest of the app, so it compiles here on its
//  own. The check calls only `replace` and `isOutdated`, with temporary folders.

import Foundation

struct SetupSnapshot {
    enum Choice { case unknown, chosen(on: Int, of: Int) }
}
enum SharedStore {
    static let appBaseDir = FileManager.default.temporaryDirectory
}
enum PipelineArchive {
    enum Outcome { case upToDate }
    static func refresh(saver: URL, baseDir: URL) -> Outcome { .upToDate }
}
