import AppKit
import Music
import Playback
import SwiftUI

@main @MainActor
struct CadenceApp: App {
  @State private var workspace = Workspace()
  @AppStorage("appearance") private var appearance = Appearance.system

  var body: some Scene {
    Window("Cadence", id: "main") {
      MainWindow()
        .environment(workspace)
        .environment(workspace.player)
        .preferredColorScheme(appearance.scheme)
        .frame(minWidth: 900, minHeight: 610)
        .onAppear {
          workspace.player.enableMediaKeys()
          NSApp.setActivationPolicy(.regular)
          NSApp.activate(ignoringOtherApps: true)
        }
        .onReceive(
          NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
        ) { _ in
          workspace.player.shutdown()
        }
    }
    .windowStyle(.hiddenTitleBar)
    .defaultSize(width: 1180, height: 790)
    .commands {
      CommandGroup(replacing: .newItem) {}
      CommandMenu("Navigate") {
        Button("Back") { workspace.back() }.keyboardShortcut("[").disabled(workspace.path.isEmpty)
        Button("Forward") { workspace.forward() }.keyboardShortcut("]").disabled(
          workspace.ahead.isEmpty)
        Divider()
        ForEach(Array(Destination.allCases.enumerated()), id: \.offset) { offset, item in
          Button(item.title) { workspace.select(item) }
            .keyboardShortcut(KeyEquivalent(Character(String(offset + 1))))
        }
        Divider()
        AppearanceMenus()
      }
      CommandGroup(after: .textEditing) {
        Button("Search") { workspace.focusSearch = true }
          .keyboardShortcut("f")
        Button("Refresh") { workspace.refresh() }
          .keyboardShortcut("r")
          .disabled(workspace.route.request == nil)
      }
      CommandMenu("Playback") {
        Button(workspace.player.active ? "Pause" : "Play") { workspace.player.toggle() }
          .keyboardShortcut(.space, modifiers: [])
          .disabled(
            workspace.focusSearch || workspace.musicPage != nil || workspace.player.current == nil)
        Button("Previous") { workspace.player.previous() }
          .keyboardShortcut(.leftArrow)
          .disabled(workspace.musicPage != nil || workspace.player.current == nil)
        Button("Next") { workspace.player.next() }
          .keyboardShortcut(.rightArrow)
          .disabled(workspace.musicPage != nil || !workspace.player.canAdvance)
        Divider()
        Button("Queue") { workspace.toggle(.queue) }.keyboardShortcut(
          "u", modifiers: [.command, .option])
        Button("Lyrics") { workspace.toggle(.lyrics) }.keyboardShortcut(
          "l", modifiers: [.command, .shift])
      }
    }
  }
}
