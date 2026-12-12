import AppKit
import Music
import Playback
import SwiftUI

extension Color {
  static let cadence = Color(red: 0.91, green: 0.20, blue: 0.34)
}

@main @MainActor
struct CadenceApp: App {
  @State private var workspace = Workspace()

  var body: some Scene {
    Window("Cadence", id: "main") {
      MainWindow()
        .environment(workspace)
        .environment(workspace.player)
        .tint(.cadence)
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
    .defaultSize(width: 1180, height: 790)
    .commands {
      CommandGroup(replacing: .newItem) {}
      SidebarCommands()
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
          .disabled(workspace.focusSearch || workspace.player.current == nil)
        Button("Previous") { workspace.player.previous() }
          .keyboardShortcut(.leftArrow)
          .disabled(workspace.player.current == nil)
        Button("Next") { workspace.player.next() }
          .keyboardShortcut(.rightArrow)
          .disabled(!workspace.player.canAdvance)
        Divider()
        Button("Queue") { workspace.toggle(.queue) }.keyboardShortcut(
          "u", modifiers: [.command, .option])
        Button("Lyrics") { workspace.toggle(.lyrics) }.keyboardShortcut(
          "l", modifiers: [.command, .shift])
      }
    }
  }
}

struct MainWindow: View {
  @Environment(Workspace.self) private var workspace
  @Environment(Player.self) private var player
  @FocusState private var focused: Bool

  var body: some View {
    @Bindable var model = workspace
    VStack(spacing: 0) {
      NavigationSplitView {
        List(
          selection: Binding(
            get: { workspace.selection },
            set: { section in
              if let section { workspace.visit(.section(section)) }
            })
        ) {
          ForEach([Destination.home, .explore], id: \.self) { destination in
            Label(destination.title, systemImage: destination.icon).tag(destination)
          }
          Section("Library") {
            ForEach([Destination.favorites, .history], id: \.self) { destination in
              Label(destination.title, systemImage: destination.icon).tag(destination)
            }
          }
        }
        .listStyle(.sidebar)
        .navigationTitle("Cadence")
        .navigationSplitViewColumnWidth(min: 162, ideal: 194, max: 245)
        .safeAreaInset(edge: .bottom) {
          if let message = player.library.storageError {
            Text(message).font(.caption).foregroundStyle(.secondary).padding()
          }
        }
      } detail: {
        Group {
          switch workspace.route {
          case .section(.favorites): LocalTracks(favorites: true)
          case .section(.history): LocalTracks(favorites: false)
          default:
            if let request = workspace.route.request {
              CatalogView(request: request)
                .id(request)
            }
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .toolbar {
          ToolbarItem(placement: .navigation) {
            Button("Back", systemImage: "chevron.left") { workspace.back() }
              .disabled(workspace.path.isEmpty)
              .keyboardShortcut("[", modifiers: .command)
          }
          ToolbarItem(placement: .principal) {
            HStack(spacing: 7) {
              Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
              TextField("Search YouTube Music", text: $model.search)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit { workspace.submit() }
                .onExitCommand {
                  workspace.search = ""
                  focused = false
                }
              if !workspace.search.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") {
                  workspace.search = ""
                  focused = true
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
              }
            }
            .padding(.horizontal, 12)
            .frame(minWidth: 210, idealWidth: 350, maxWidth: 420, minHeight: 30)
            .background(.secondary.opacity(0.10), in: Capsule())
            .overlay(
              Capsule().stroke(focused ? Color.cadence.opacity(0.7) : Color.clear, lineWidth: 2))
          }
          ToolbarItem(placement: .primaryAction) {
            Button("Refresh", systemImage: "arrow.clockwise") { workspace.refresh() }
              .disabled(workspace.route.request == nil)
          }
        }
      }
      .navigationSplitViewStyle(.balanced)
      .inspector(
        isPresented: Binding(
          get: { workspace.panel != nil }, set: { if !$0 { workspace.panel = nil } })
      ) {
        Inspector()
          .inspectorColumnWidth(min: 245, ideal: 305, max: 410)
      }
      Divider()
      PlayerBar()
    }
    .onChange(of: workspace.focusSearch) { _, value in focused = value }
    .onChange(of: focused) { _, value in workspace.focusSearch = value }
  }
}
