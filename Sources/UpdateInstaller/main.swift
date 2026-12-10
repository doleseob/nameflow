import AppKit
import Darwin
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 5,
      let parent = Int32(arguments[1]), parent > 1 else { exit(1) }
let destination = URL(fileURLWithPath: arguments[2], isDirectory: true)
let staging = URL(fileURLWithPath: arguments[3], isDirectory: true)
let work = URL(fileURLWithPath: arguments[4], isDirectory: true)
let installedContents = destination.appendingPathComponent("Contents", isDirectory: true)
let stagedContents = staging.appendingPathComponent("Contents", isDirectory: true)
let statusFile = work.appendingPathComponent("installed")
let timeout = Date().addingTimeInterval(30)
while kill(parent, 0) == 0 && Date() < timeout { usleep(100_000) }
guard kill(parent, 0) != 0, errno == ESRCH else { exit(2) }

func swapContents() -> Bool {
    installedContents.path.withCString { installed in
        stagedContents.path.withCString { staged in
            renamex_np(installed, staged, UInt32(RENAME_SWAP)) == 0
        }
    }
}

func relaunch() -> Bool {
    let opener = Process()
    opener.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    opener.arguments = ["-n", destination.path]
    do { try opener.run(); opener.waitUntilExit(); return opener.terminationStatus == 0 }
    catch { return false }
}

if swapContents() {
    try? Data("ok".utf8).write(to: statusFile, options: .atomic)
    if !relaunch() {
        try? FileManager.default.removeItem(at: statusFile)
        if swapContents() { _ = relaunch() }
    }
} else {
    _ = relaunch()
}
try? FileManager.default.removeItem(at: staging.deletingLastPathComponent())
try? FileManager.default.removeItem(at: work.appendingPathComponent("UpdateInstaller"))
