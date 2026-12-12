import Music
import Playback
import SwiftUI

struct MainWindow: View {
  @Environment(Workspace.self) private var workspace
  @Environment(Player.self) private var player
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var mode
  @AppStorage("theme") private var theme = Theme.apple

  var body: some View {
    @Bindable var workspace = workspace
    let palette = Palette(theme: theme, mode: mode)
    VStack(spacing: 0) {
      Header().zIndex(1)
      HStack(spacing: 0) {
        NavigationRail()
        Group {
          switch workspace.route {
          case .artistSongs(let link):
            ArtistSongList(artist: link).id(link.browse).id(workspace.reload)
          case .section(.home): HomeView()
          case .section(.account): AccountView()
          case .accountPlaylist(let original):
            if let profile = workspace.account.profile {
              let link =
                profile.playlists.first(where: { $0.browse == original.browse }) ?? original
              LibraryFeedView(source: .playlist(link)).id(link).id(workspace.reload)
            } else {
              AccountView()
            }
          case .section(.favorites):
            PersonalTracks(favorites: true, source: $workspace.favoritesSource)
          case .section(.history):
            PersonalTracks(favorites: false, source: $workspace.historySource)
          default:
            if let request = workspace.route.request { CatalogView(request: request).id(request) }
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.backdrop)
        .background(palette.surface)
        .clipShape(
          RoundedRectangle(cornerRadius: theme == .apple ? 15 : theme.radius, style: .continuous))
        if workspace.panel != nil {
          Inspector()
            .frame(width: 280)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: theme.radius))
            .padding(.leading, 10)
        }
      }
      .padding(.trailing, 12)
      if let message = player.library.storageError {
        Text(verbatim: message).font(.caption).foregroundStyle(.secondary)
      }
      PlayerBar()
    }
    .background(palette.base)
    .disabled(workspace.nowPlaying != nil)
    .accessibilityHidden(workspace.nowPlaying != nil)
    .overlay {
      if let track = player.current, let panel = workspace.nowPlaying {
        MusicStage(track: track, panel: panel)
          .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
      }
    }
    .animation(reduceMotion ? nil : .easeInOut(duration: 0.26), value: workspace.nowPlaying != nil)
    .onChange(of: player.current == nil) { _, empty in
      if empty { workspace.collapsePlayer() }
    }
    .disabled(workspace.playback.showingSite)
    .allowsHitTesting(!workspace.playback.showingSite)
    .accessibilityHidden(workspace.playback.showingSite)
    .overlay {
      if let page = workspace.playback.page {
        MusicSiteOverlay(page: page)
          .id(page.id)
          .opacity(workspace.playback.showingSite ? 1 : 0)
          .allowsHitTesting(workspace.playback.showingSite)
          .accessibilityHidden(!workspace.playback.showingSite)
      }
    }
    .animation(
      reduceMotion ? nil : .easeInOut(duration: 0.18), value: workspace.playback.showingSite
    )
    .environment(\.palette, palette)
    .modifier(AccountEditPresentation())
    .focusEffectDisabled(!workspace.keyboardNavigation)
    .onKeyPress(.tab) {
      workspace.keyboardNavigation = true
      return .ignored
    }
    .onAppear { workspace.account.restore() }
    .onChange(of: workspace.account.connected) { _, connected in
      if !connected { workspace.forgetAccountViews() }
    }
    .alert(
      "Could not play top songs",
      isPresented: Binding(
        get: { workspace.artists.message != nil },
        set: { if !$0 { workspace.artists.message = nil } }
      )
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(verbatim: workspace.artists.message ?? "")
    }
    .sheet(
      item: Binding(
        get: { workspace.account.login },
        set: { if $0 == nil { workspace.account.cancelLogin() } }
      )
    ) { browser in LoginSheet(browser: browser) }
    .sheet(item: $workspace.musicPage, onDismiss: { player.enableMediaKeys() }) { page in
      MusicSheet(page: page)
    }
    .tint(palette.accent)
    .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: palette)
    .ignoresSafeArea(.container, edges: .top)
  }
}

private struct NavigationRail: View {
  @Environment(Workspace.self) private var workspace
  @Environment(\.palette) private var palette
  @State private var hover: Destination?

  var body: some View {
    VStack(spacing: 12) {
      ForEach(Destination.allCases, id: \.self) { item in
        let selected = workspace.selection == item
        if item == .account { Spacer() }
        if item == .favorites {
          Divider().frame(width: 25).padding(.vertical, 6)
        }
        Button {
          workspace.select(item)
        } label: {
          Group {
            if item == .account, let profile = workspace.account.profile {
              Artwork(url: profile.avatar, size: 30, kind: .avatar).id(ObjectIdentifier(profile))
            } else {
              Image(systemName: item.icon)
            }
          }
          .symbolVariant(selected ? .fill : .none)
          .font(.system(size: 20, weight: selected ? .semibold : .medium))
          .foregroundStyle(
            selected ? palette.accent : Color.primary.opacity(hover == item ? 1 : 0.62)
          )
          .frame(width: palette.theme == .material ? 58 : 44, height: 42)
          .background(
            selectionColor(selected, hovered: hover == item),
            in: RoundedRectangle(cornerRadius: palette.theme.radius, style: .continuous)
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(
          item == .account && !workspace.account.connected ? "Sign in to YouTube Music" : item.title
        )
        .onHover { hover = $0 ? item : nil }
      }
    }
    .padding(.bottom, 12)
    .padding(.top, 13)
    .frame(width: palette.theme.railWidth)
  }

  private func selectionColor(_ selected: Bool, hovered: Bool) -> Color {
    if selected && palette.theme != .spotify {
      return palette.accent.opacity(palette.theme == .material ? 0.2 : 0.12)
    }
    return Color.primary.opacity(hovered ? 0.07 : 0)
  }
}

private struct Header: View {
  @Environment(Workspace.self) private var workspace
  @Environment(\.palette) private var palette
  @FocusState private var focused: Bool
  @State private var suggestions: [String] = []
  @State private var selected: Int?

  var body: some View {
    @Bindable var workspace = workspace
    HStack(spacing: 16) {
      HStack(spacing: 14) {
        Button("Back", systemImage: "chevron.left") { workspace.back() }
          .disabled(workspace.path.isEmpty)
          .help("Back")
        Button("Forward", systemImage: "chevron.right") { workspace.forward() }
          .disabled(workspace.ahead.isEmpty)
          .help("Forward")
        Text(verbatim: "Cadence")
          .font(.system(size: 19, weight: .bold, design: .rounded)).tracking(-0.5)
          .padding(.leading, 4).fixedSize()
      }
      .padding(.leading, 94)
      .frame(maxWidth: .infinity, alignment: .leading)
      HStack(spacing: 9) {
        Image(systemName: "magnifyingglass")
        TextField("Search YouTube Music", text: $workspace.search)
          .textFieldStyle(.plain)
          .foregroundStyle(.primary)
          .focused($focused)
          .onSubmit {
            if let selected, suggestions.indices.contains(selected) {
              workspace.search = suggestions[selected]
            }
            workspace.submit()
          }
          .onKeyPress(.downArrow) { moveSelection(by: 1) }
          .onKeyPress(.upArrow) { moveSelection(by: -1) }
          .onExitCommand {
            workspace.search = ""
            focused = false
          }
        if workspace.search.isEmpty && !focused {
          Text(verbatim: "⌘ F").font(.caption.weight(.medium))
        } else if !workspace.search.isEmpty {
          Button("Clear", systemImage: "xmark.circle.fill") {
            workspace.search = ""
            focused = true
          }
          .labelStyle(.iconOnly).buttonStyle(.plain)
        }
      }
      .foregroundStyle(.secondary)
      .padding(.horizontal, 14)
      .font(.body)
      .frame(width: 350, height: 34)
      .background(Color.primary.opacity(0.065), in: Capsule())
      .overlay(Capsule().stroke(focused ? palette.accent.opacity(0.7) : .clear, lineWidth: 1.5))
      HStack(spacing: 14) {
        Button("Refresh", systemImage: "arrow.clockwise") { workspace.refresh() }
          .frame(width: 28, height: 32)
          .disabled(!workspace.canRefresh)
          .help("Refresh")
        Divider().frame(height: 16)
        AppearanceMenus()
          .fixedSize()
          .frame(width: 30, height: 32)
      }
      .fixedSize()
      .padding(.trailing, 20)
      .frame(maxWidth: .infinity, alignment: .trailing)
    }
    .labelStyle(.iconOnly)
    .buttonStyle(.plain)
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .font(.system(size: 15, weight: .medium))
    .frame(height: 62)
    .overlay(alignment: .top) {
      if focused && !suggestions.isEmpty {
        VStack(spacing: 2) {
          ForEach(suggestions.indices, id: \.self) { index in
            let item = suggestions[index]
            Button {
              workspace.search = item
              workspace.submit()
            } label: {
              HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                Text(verbatim: item).lineLimit(1)
                Spacer()
                if selected == index { Image(systemName: "return").foregroundStyle(.secondary) }
              }
              .font(.body)
              .padding(.horizontal, 10).frame(height: 32)
              .background(
                selected == index ? palette.accent.opacity(0.12) : .clear,
                in: RoundedRectangle(cornerRadius: 8)
              )
              .contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { if $0 { selected = index } }
          }
        }
        .padding(6).frame(width: 350).fixedSize(horizontal: false, vertical: true)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 15))
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        .offset(y: 54)
      }
    }
    .task(id: focused ? workspace.search : "") {
      selected = nil
      suggestions = []
      guard focused, !workspace.search.isEmpty else { return }
      let input = workspace.search
      do {
        try await Task.sleep(for: .milliseconds(280))
        let result = try await workspace.player.client.suggestions(for: input)
        if !Task.isCancelled && focused && input == workspace.search { suggestions = result }
      } catch {
        // Suggestions are optional. Return still submits the typed search.
      }
    }
    .onChange(of: workspace.focusSearch) { _, value in focused = value }
    .onChange(of: focused) { _, value in workspace.focusSearch = value }
  }

  private func moveSelection(by delta: Int) -> KeyPress.Result {
    guard !suggestions.isEmpty else { return .ignored }
    let next = (selected ?? (delta > 0 ? -1 : suggestions.count)) + delta
    selected = suggestions.indices.contains(next) ? next : nil
    return .handled
  }
}
