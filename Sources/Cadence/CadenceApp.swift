import AppKit
import Music
import Playback
import SwiftUI

@main @MainActor
struct CadenceApp: App {
  @State private var workspace = Workspace()
  @AppStorage(InterfaceLanguage.key) private var language = InterfaceLanguage.system
  @AppStorage("appearance") private var appearance = Appearance.system

  var body: some Scene {
    Window("Cadence", id: "main") {
      MainWindow()
        .environment(workspace)
        .environment(\.locale, language.locale)
        .environment(workspace.player)
        .preferredColorScheme(appearance.scheme)
        .frame(minWidth: 900, minHeight: 610)
        .background { HideOnClose().allowsHitTesting(false) }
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
      CommandGroup(after: .appSettings) {
        InterfaceLanguageMenu().environment(\.locale, language.locale)
      }
      CommandMenu(String(interface: "Navigate")) {
        navigation.environment(\.locale, language.locale)
      }
      CommandGroup(after: .textEditing) {
        search.environment(\.locale, language.locale)
      }
      CommandMenu(String(interface: "Playback")) {
        playback.environment(\.locale, language.locale)
      }
    }
  }

  @ViewBuilder private var navigation: some View {
    Button("Back") { workspace.back() }.keyboardShortcut("[").disabled(
      workspace.path.isEmpty && workspace.nowPlaying == nil)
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

  @ViewBuilder private var search: some View {
    Button("Search") {
      workspace.collapsePlayer()
      workspace.focusSearch = true
    }
    .keyboardShortcut("f")
    Button("Refresh") { workspace.refresh() }
      .keyboardShortcut("r")
      .disabled(!workspace.canRefresh)
  }

  @ViewBuilder private var playback: some View {
    Button(workspace.player.active ? "Pause" : "Play") { workspace.player.toggle() }
      .keyboardShortcut(.space, modifiers: [])
      .disabled(
        workspace.focusSearch || workspace.musicPage != nil || workspace.player.current == nil)
    Button("Previous") { workspace.player.previous() }
      .keyboardShortcut(.leftArrow)
      .disabled(
        workspace.focusSearch || workspace.musicPage != nil || workspace.player.current == nil)
    Button("Next") { workspace.player.next() }
      .keyboardShortcut(.rightArrow)
      .disabled(
        workspace.focusSearch || workspace.musicPage != nil || !workspace.player.canAdvance)
    Group {
      Button("Skip Back 10 Seconds") {
        workspace.player.seek(to: workspace.player.timeline.elapsed - 10)
      }.keyboardShortcut(.leftArrow, modifiers: [.command, .shift])
      Button("Skip Forward 10 Seconds") {
        workspace.player.seek(to: workspace.player.timeline.elapsed + 10)
      }.keyboardShortcut(.rightArrow, modifiers: [.command, .shift])
    }.disabled(
      !workspace.player.canSeek || workspace.playback.notice == .sponsored
        || workspace.focusSearch || workspace.musicPage != nil)
    Divider()
    Button("Volume Up") { workspace.player.volume = min(1, workspace.player.volume + 0.05) }
      .keyboardShortcut(.upArrow).disabled(workspace.musicPage != nil || workspace.focusSearch)
    Button("Volume Down") { workspace.player.volume = max(0, workspace.player.volume - 0.05) }
      .keyboardShortcut(.downArrow).disabled(
        workspace.musicPage != nil || workspace.focusSearch)
    Divider()
    Button("Queue") { workspace.toggle(.queue) }.keyboardShortcut(
      "u", modifiers: [.command, .option])
    Button("Lyrics") { workspace.toggle(.lyrics) }.keyboardShortcut(
      "l", modifiers: [.command, .shift])
  }
}

private struct HideOnClose: NSViewRepresentable {
  final class Anchor: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let button = window?.standardWindowButton(.closeButton) else { return }
      // Keep the SwiftUI scene and playback view alive for both Close and ⌘W.
      button.target = NSApp
      button.action = #selector(NSApplication.hide(_:))
    }
  }

  func makeNSView(context: Context) -> Anchor { Anchor() }
  func updateNSView(_ view: Anchor, context: Context) {}
}
