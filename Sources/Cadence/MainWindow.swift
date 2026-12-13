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
        if let panel = workspace.panel {
          Inspector(panel: panel)
            .frame(width: 280)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: theme.radius))
            .padding(.leading, 10)
            .transition(.move(edge: .trailing).combined(with: .opacity))
        }
      }
      .clipped()
      .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: workspace.panel != nil)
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
          .transition(reduceMotion ? .opacity : .offset(y: 14).combined(with: .opacity))
      }
    }
    .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: workspace.nowPlaying != nil)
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
    .modifier(AccountEditPresentation())
    .overlay(alignment: .bottom) { QueueConfirmation() }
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
      "Could not load top songs",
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
    .fontDesign(theme == .material ? .rounded : .default)
    .environment(\.palette, palette)
    .background { ThemeTransition(palette: palette) }
    .ignoresSafeArea(.container, edges: .top)
  }
}

private struct NavigationRail: View {
  @Environment(Workspace.self) private var workspace
  @Environment(\.palette) private var palette
  @State private var hover: Destination?

  var body: some View {
    let material = palette.theme == .material
    let selectedInk = palette.theme == .spotify ? Color.primary : palette.onSelected
    VStack(spacing: material ? 14 : 12) {
      ForEach(Destination.allCases, id: \.self) { item in
        let selected = workspace.selection == item
        if item == .account { Spacer() }
        if item == .favorites && !material {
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
            selected ? selectedInk : Color.primary.opacity(hover == item ? 1 : 0.65)
          )
          .frame(width: material ? 56 : 44, height: material ? 38 : 44)
          .background {
            if palette.theme == .spotify {
              RoundedRectangle(cornerRadius: 10)
                .fill(selected || hover == item ? palette.container : .clear)
                .overlay(alignment: .leading) {
                  if selected {
                    Capsule().fill(palette.action).frame(width: 3, height: 21).offset(x: -9)
                  }
                }
            } else if selected {
              SurfaceBackground(role: .selection)
            } else if hover == item {
              Capsule().fill(.primary.opacity(0.07))
            }
          }
          .frame(height: 44)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(.focusEffect, RoundedRectangle(cornerRadius: material ? 12 : 22))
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
}

private struct Header: View {
  @Environment(\.palette) private var palette
  @Environment(Workspace.self) private var workspace

  var body: some View {
    HStack(spacing: 10) {
      HStack(spacing: 10) {
        HStack(spacing: 0) {
          Button("Back", systemImage: "chevron.left") { workspace.back() }
            .disabled(workspace.path.isEmpty)
            .help("Back")
          Button("Forward", systemImage: "chevron.right") { workspace.forward() }
            .disabled(workspace.ahead.isEmpty)
            .help("Forward")
        }
        .buttonStyle(TransportStyle())
        .padding(2).controlSurface(.toolbar)
        Text(verbatim: "Cadence")
          .font(
            .system(
              size: 19, weight: palette.theme == .spotify ? .heavy : .bold,
              design: palette.theme == .spotify ? .default : .rounded)
          ).tracking(-0.5)
          .fixedSize()
      }
      .padding(.leading, 94)
      .frame(maxWidth: .infinity, alignment: .leading)
      HStack(spacing: 8) {
        Button("Refresh", systemImage: "arrow.clockwise") { workspace.refresh() }
          .buttonStyle(TransportStyle())
          .disabled(!workspace.canRefresh)
          .help("Refresh")
        Divider().frame(height: 16)
        AppearanceMenus()
          .fixedSize()
          .frame(width: 30, height: 32)
      }
      .padding(.horizontal, 7).padding(.vertical, 2)
      .controlSurface(.toolbar).fixedSize()
      .padding(.trailing, 20)
    }
    .overlay { SearchField() }
    .labelStyle(.iconOnly)
    .buttonStyle(.plain)
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .font(.system(size: 15, weight: .medium))
    .frame(height: 62)
  }
}
