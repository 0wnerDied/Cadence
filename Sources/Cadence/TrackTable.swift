import AppKit
import Music
import Playback
import SwiftUI

struct TrackTable: NSViewRepresentable {
  @Environment(Workspace.self) private var workspace
  @Environment(\.palette) private var palette
  let tracks: [Track]
  var loadMore: (() -> Void)?

  func makeCoordinator() -> Coordinator {
    Coordinator(workspace: workspace, palette: palette)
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
    if source.tracks.count < tracks.count, tracks.starts(with: source.tracks),
      source.palette == palette
    {
      source.tracks = tracks
      table.noteNumberOfRowsChanged()
    } else if source.tracks != tracks || source.palette != palette {
      source.tracks = tracks
      source.palette = palette
      table.reloadData()
    }
    let visible = table.rows(in: table.visibleRect)
    if visible.length > 0 { source.prefetch(at: NSMaxRange(visible) - 1) }
  }

  @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let workspace: Workspace
    var palette: Palette
    var tracks: [Track] = []
    var loadMore: (() -> Void)?

    init(workspace: Workspace, palette: Palette) {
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
        view.rootView.item.palette = palette
        return view
      }
      let content = Row(item: Item(track: tracks[row], index: row, palette: palette), source: self)
      let view = NSHostingView(rootView: content)
      view.identifier = column.identifier
      view.sizingOptions = []
      return view
    }
  }

  @Observable @MainActor fileprivate final class Item {
    var track: Track
    var index: Int
    var palette: Palette

    init(track: Track, index: Int, palette: Palette) {
      self.track = track
      self.index = index
      self.palette = palette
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
      .environment(\.palette, item.palette)
      .focusEffectDisabled(!workspace.keyboardNavigation)
      .frame(maxHeight: .infinity)
      .overlay(alignment: .bottom) { Divider().padding(.leading, 64) }
    }
  }
}
