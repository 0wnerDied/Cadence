import AppKit
import Music
import Playback
import SwiftUI

struct TrackTable: NSViewRepresentable {
  @Environment(Workspace.self) private var workspace
  @Environment(\.palette) private var palette
  @Environment(\.locale) private var locale
  let tracks: [Track]
  var loadMore: (() -> Void)?

  func makeCoordinator() -> Coordinator {
    Coordinator(workspace: workspace, palette: palette, locale: locale)
  }

  func makeNSView(context: Context) -> NSScrollView {
    let table = NSTableView()
    table.headerView = nil
    table.style = .plain
    table.backgroundColor = .clear
    table.selectionHighlightStyle = .none
    table.intercellSpacing = .zero
    table.rowHeight = 60
    table.usesAutomaticRowHeights = false
    let column = NSTableColumn(identifier: .init("track"))
    column.resizingMask = .autoresizingMask
    table.addTableColumn(column)
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    table.delegate = context.coordinator
    table.dataSource = context.coordinator
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = table
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let table = scroll.documentView as? NSTableView else { return }
    let source = context.coordinator
    source.loadMore = loadMore
    if source.palette != palette { source.palette = palette }
    if source.locale != locale { source.locale = locale }
    if source.tracks.count < tracks.count, tracks.starts(with: source.tracks) {
      source.tracks = tracks
      table.noteNumberOfRowsChanged()
    } else if source.tracks != tracks {
      source.tracks = tracks
      table.reloadData()
    }
    let visible = table.rows(in: table.visibleRect)
    if visible.length > 0 { source.prefetch(at: NSMaxRange(visible) - 1) }
  }

  @Observable @MainActor
  final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let workspace: Workspace
    var palette: Palette
    var locale: Locale
    @ObservationIgnored var tracks: [Track] = []
    @ObservationIgnored var loadMore: (() -> Void)?

    init(workspace: Workspace, palette: Palette, locale: Locale) {
      self.locale = locale
      self.workspace = workspace
      self.palette = palette
    }

    func numberOfRows(in tableView: NSTableView) -> Int { tracks.count }

    func prefetch(at row: Int) {
      guard row >= tracks.count - 12, let loadMore else { return }
      self.loadMore = nil
      Task { @MainActor in loadMore() }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
      guard let column, tracks.indices.contains(row) else { return nil }
      prefetch(at: row)
      if let view = tableView.makeView(withIdentifier: column.identifier, owner: nil)
        as? NSHostingView<Row>
      {
        view.rootView.item.index = row
        view.rootView.item.track = tracks[row]
        return view
      }
      let content = Row(item: Item(track: tracks[row], index: row), source: self)
      let view = NSHostingView(rootView: content)
      view.identifier = column.identifier
      view.sizingOptions = []
      return view
    }
  }

  @Observable @MainActor fileprivate final class Item {
    var track: Track
    var index: Int

    init(track: Track, index: Int) {
      self.track = track
      self.index = index
    }
  }

  private struct Row: View {
    let item: Item
    let source: Coordinator

    var body: some View {
      let workspace = source.workspace
      TrackRow(track: item.track) {
        workspace.player.activate(source.tracks, at: item.index)
      }
      .environment(workspace)
      .environment(workspace.player)
      .environment(\.palette, source.palette)
      .environment(\.locale, source.locale)
      .fontDesign(source.palette.theme == .material ? .rounded : .default)
      .focusEffectDisabled(!workspace.keyboardNavigation)
      .frame(maxHeight: .infinity)
      .overlay(alignment: .bottom) { Divider().padding(.leading, 64) }
    }
  }
}
