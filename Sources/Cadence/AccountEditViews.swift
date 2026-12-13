import Music
import SwiftUI

extension EnvironmentValues {
  @Entry var editablePlaylist: CollectionLink?
}

struct AccountTrackActions: View {
  @Environment(Workspace.self) private var workspace
  @Environment(\.editablePlaylist) private var playlist
  let track: Track

  var body: some View {
    Button("Save to YouTube Music Playlist…", systemImage: "text.badge.plus") {
      workspace.editor.perform(.add(track), in: workspace)
    }
    if let playlist {
      Button("Remove from This Playlist", systemImage: "minus.circle", role: .destructive) {
        workspace.editor.perform(.remove(track, playlist), in: workspace)
      }
    }
    Menu("Rate on YouTube Music", systemImage: "hand.thumbsup") {
      Button("Like", systemImage: "hand.thumbsup") { rate(.like) }
      Button("Dislike", systemImage: "hand.thumbsdown") { rate(.dislike) }
      Button("Clear Rating", systemImage: "minus.circle") { rate(.neutral) }
    }
  }

  private func rate(_ rating: SongRating) {
    workspace.editor.perform(.rate(track, rating), in: workspace)
  }
}

struct NewPlaylistButton: View {
  @Environment(Workspace.self) private var workspace
  @State private var presenting = false

  var body: some View {
    Button("New Private Playlist", systemImage: "plus") { presenting = true }
      .disabled(workspace.editor.busy || workspace.account.refreshing)
      .sheet(isPresented: $presenting) { PlaylistNameForm() }
  }
}

struct PlaylistEditMenu: View {
  @Environment(Workspace.self) private var workspace
  @State private var renaming = false
  @State private var deleting = false
  let link: CollectionLink

  var body: some View {
    Menu {
      Button("Rename Playlist…", systemImage: "pencil") { renaming = true }
      Divider()
      Button("Delete Playlist…", systemImage: "trash", role: .destructive) { deleting = true }
    } label: {
      Label("Edit Playlist", systemImage: "ellipsis")
    }
    .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    .frame(width: 32, height: 32).controlSurface()
    .help("Edit Playlist")
    .disabled(workspace.editor.busy || workspace.account.refreshing)
    .sheet(isPresented: $renaming) { PlaylistNameForm(link: link) }
    .alert("Delete playlist from YouTube Music?", isPresented: $deleting) {
      Button("Cancel", role: .cancel) {}
      Button("Delete", role: .destructive) {
        workspace.editor.perform(.delete(link), in: workspace)
      }
    } message: {
      Text(verbatim: link.title)
    }
  }
}

private struct PlaylistNameForm: View {
  @Environment(Workspace.self) private var workspace
  @Environment(\.dismiss) private var dismiss
  let link: CollectionLink?
  @State private var name: String

  init(link: CollectionLink? = nil) {
    self.link = link
    _name = State(initialValue: link?.title ?? "")
  }

  var body: some View {
    let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let duplicate =
      workspace.account.profile?.playlists.contains {
        $0.title == title && $0.browse != link?.browse
      } == true
    VStack(alignment: .leading, spacing: 16) {
      Label(
        link == nil ? "New Private Playlist" : "Rename Playlist",
        systemImage: link == nil ? "lock" : "pencil"
      )
      .font(.title3.weight(.semibold))
      TextField("Playlist name", text: $name)
        .textFieldStyle(.plain).padding(.horizontal, 14).frame(height: 36).controlSurface(.field)
      if duplicate {
        Text("A playlist with this name already exists.").foregroundStyle(.secondary)
      }
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.actionButton().keyboardShortcut(.cancelAction)
        Button(link == nil ? "Create" : "Save") {
          dismiss()
          workspace.editor.perform(link.map { .rename($0, title) } ?? .create(title), in: workspace)
        }
        .actionButton(prominent: true)
        .keyboardShortcut(.defaultAction)
        .disabled(
          title.isEmpty || title == link?.title || title.count > 150 || duplicate
            || workspace.editor.busy || !workspace.account.connected)
      }
    }
    .padding(24).frame(width: 390)
  }
}

struct AccountEditPresentation: ViewModifier {
  @Environment(Workspace.self) private var workspace

  func body(content: Content) -> some View {
    let editor = workspace.editor
    content
      .background {
        if let page = editor.page {
          AccountWebView(view: page.view).id(page.id).opacity(0)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
      }
      .overlay(alignment: .bottom) {
        if editor.busy || editor.success != nil {
          HStack(spacing: 8) {
            if let success = editor.success {
              Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
              Text(verbatim: success)
            } else {
              ProgressView().controlSize(.small)
              Text("Updating YouTube Music…")
            }
          }
          .font(.callout.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 10)
          .controlSurface(.floating)
          .padding(.bottom, 98).allowsHitTesting(false)
        }
      }
      .sheet(item: Binding(get: { editor.choices }, set: { if $0 == nil { editor.select(nil) } })) {
        choices in
        SavePlaylistPicker(choices: choices)
      }
      .alert(
        "Could not update YouTube Music",
        isPresented: Binding(get: { editor.error != nil }, set: { if !$0 { editor.error = nil } })
      ) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(verbatim: editor.error ?? "")
      }
  }
}

private struct SavePlaylistPicker: View {
  @Environment(Workspace.self) private var workspace
  let choices: PlaylistChoices

  var body: some View {
    let grouped = Dictionary(grouping: choices.titles, by: { $0 })
    VStack(alignment: .leading, spacing: 14) {
      Text("Save to Playlist").font(.title3.bold())
      Text(verbatim: choices.track.title).lineLimit(1).foregroundStyle(.secondary)
      List(choices.titles.indices, id: \.self) { index in
        let name = choices.titles[index]
        Button {
          workspace.editor.select(name)
        } label: {
          Label(name, systemImage: "music.note.list").lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(grouped[name]?.count != 1)
      }
      .listStyle(.inset).frame(height: min(300, CGFloat(choices.titles.count) * 50 + 12))
      if grouped.count != choices.titles.count {
        Text("Rename playlists with identical names before saving.").foregroundStyle(.secondary)
      }
      Button("Cancel") { workspace.editor.select(nil) }
        .actionButton().keyboardShortcut(.cancelAction).frame(
          maxWidth: .infinity, alignment: .trailing)
    }
    .padding(22).frame(width: 390)
  }
}
