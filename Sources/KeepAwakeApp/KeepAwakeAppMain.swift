import KeepAwakeCore
import SwiftUI

@main enum Entry {
  @MainActor static func main() {
    let args = CommandLine.arguments
    if let i = args.firstIndex(of: "--render-previews") {
      _ = NSApplication.shared
      guard args.indices.contains(i + 1) else { exit(64) }
      do {
        try PreviewRenderer.run(URL(fileURLWithPath: args[i + 1]))
        exit(0)
      } catch {
        print(error)
        exit(1)
      }
    }
    KeepAwakeAppMain.main()
  }
}
struct KeepAwakeAppMain: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
  var body: some Scene {
    let model = delegate.model
    MenuBarExtra {
      PopoverView(model: model).preferredColorScheme(.dark)
    } label: {
      let label = "KeepAwake, \(model.status), \(model.reason)"
      Image(nsImage: MenuBarIconRenderer.image(model.icon, model.solid)).accessibilityLabel(label)
        .help(label)
    }.menuBarExtraStyle(.window)
    Settings {
      SettingsView(model: model, primary: false).frame(width: 780, height: 536)
        .preferredColorScheme(.dark)
    }
    Window("KeepAwake Settings", id: "settings") {
      SettingsView(model: model).preferredColorScheme(.dark)
    }.defaultSize(width: 780, height: 536)
    Window("Logs & Diagnostics", id: "logs") {
      LogsWindowView(model: model).preferredColorScheme(.dark)
    }.defaultSize(width: 880, height: 560)
  }
}
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
  let model = KeepAwakeViewModel()
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    Task { await model.launch() }
  }
  func applicationDidBecomeActive(_ notification: Notification) { model.checkServices() }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let manager = model.manager else { return .terminateNow }
    guard !model.quitting else { return .terminateLater }
    model.quitting = true
    Task {
      await model.server?.stop()
      var result = await manager.stop(reason: .quit)
      while result.status == .recoveryRequired {
        let alert = NSAlert()
        alert.messageText = "Sleep restoration could not be verified"
        alert.informativeText =
          "SleepDisabled may still be enabled. Retry restoration of a recorded override or review Safe Restore Sleep Settings."
        for title in ["Retry Restore", "Cancel Quit", "Quit Anyway"] {
          alert.addButton(withTitle: title)
        }
        let choice = alert.runModal()
        if choice == .alertFirstButtonReturn {
          if let verified = try? await manager.recover() { result = verified }
          continue
        }
        if choice == .alertThirdButtonReturn {
          let check = NSAlert()
          check.messageText = "Quit with unresolved sleep settings?"
          check.informativeText =
            "System sleep may remain disabled. The recovery record will be preserved."
          check.addButton(withTitle: "Cancel")
          check.addButton(withTitle: "Quit Anyway")
          if check.runModal() == .alertSecondButtonReturn { break }
        }
        model.quitting = false
        await model.connect()
        sender.reply(toApplicationShouldTerminate: false)
        return
      }
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
}
extension OpenWindowAction {
  @MainActor func raise(_ id: String) {
    NSApp.activate(ignoringOtherApps: true)
    self(id: id)
  }
}
