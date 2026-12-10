import AppKit
import Darwin
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 5,
      let parent = Int32(arguments[1]), parent > 1 else { exit(1) }
let destination = URL(fileURLWithPath: arguments[2], isDirectory: true)
let staging = URL(fileURLWithPath: arguments[3], isDirectory: true)
let work = URL(fileURLWithPath: arguments[4], isDirectory: true)
let statusFile = work.appendingPathComponent("status")
func recordFailure(_ message: String) {
    try? Data(message.utf8).write(to: statusFile, options: .atomic)
}
let timeout = Date().addingTimeInterval(30)
while kill(parent, 0) == 0 && Date() < timeout { usleep(100_000) }
guard kill(parent, 0) != 0, errno == ESRCH else { exit(2) }

func swapApp() -> Bool {
    destination.path.withCString { installed in
        staging.path.withCString { staged in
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

// Keep the previous bundle until Launch Services accepts the restart.
if swapApp() {
    if !relaunch() {
        recordFailure("Launch Services could not open the replacement app.")
        guard swapApp() else { exit(3) }
        _ = relaunch()
    }
} else {
    let failure = errno
    recordFailure("renamex_np: \(String(cString: strerror(failure))) (\(failure))")
    _ = relaunch()
}
try? FileManager.default.removeItem(at: staging.deletingLastPathComponent())
