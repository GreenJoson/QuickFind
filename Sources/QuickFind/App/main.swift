import AppKit
import Darwin

if CommandLine.arguments.count >= 2 && CommandLine.arguments[1] == "--qf-privileged-app-remove" {
    let code = DiskCleanerEngine.runPrivilegedHelperCLI(arguments: Array(CommandLine.arguments.dropFirst(2)))
    exit(code)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
