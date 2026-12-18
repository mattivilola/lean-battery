import AppKit

@main
enum LeanBatteryMain {
    @MainActor
    static func main() {
        if let exitCode = CLI.handleIfRequested() {
            exit(exitCode)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
