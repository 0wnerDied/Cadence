import SwiftUI

struct SearchField: View {
  @Environment(Workspace.self) private var workspace
  @Environment(\.palette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @FocusState private var focused: Bool
  @State private var suggestions: [String] = []
  @State private var selected: String?
  @State private var clearing = false
  @State private var hovering = false
  @State private var cleared = false

  private var history: Bool { workspace.search.isEmpty }
  private var items: [String] {
    history ? workspace.player.library.recentSearches : suggestions
  }

  private let fieldWidth: CGFloat = 350
  private let controlSize: CGFloat = 36
  private var ink: Color { .primary.opacity(contrast == .increased ? 1 : 0.76) }

  var body: some View {
    let expanded = hovering || workspace.focusSearch || !history
    VStack(spacing: 6) {
      HStack(spacing: 0) {
        if workspace.focusSearch || !history {
          editor
        } else {
          Button {
            workspace.focusSearch = true
          } label: {
            Image(systemName: "magnifyingglass")
              .frame(width: controlSize)
              .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
              .contentShape(Capsule())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Search YouTube Music")
          .help("Search YouTube Music")
        }
      }
      .foregroundStyle(.primary)
      .frame(width: expanded ? fieldWidth : controlSize, height: controlSize)
      .controlGlass(interactive: !workspace.focusSearch && history)
      .overlay {
        if workspace.focusSearch || contrast == .increased {
          Capsule().strokeBorder(
            contrast == .increased ? Color.primary : palette.accent,
            lineWidth: contrast == .increased ? 2 : 1.5
          )
          .allowsHitTesting(false)
        }
      }
      if focused && !items.isEmpty { results }
    }
    .fixedSize(horizontal: false, vertical: true)
    .onHover { inside in
      hovering = inside
      if !inside && history && cleared { dismiss() }
    }
    .background {
      if focused { SearchRegion(dismiss: dismiss) }
    }
    .frame(height: controlSize, alignment: .top)
    .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: expanded)
    .onChange(of: workspace.focusSearch) { _, value in focused = value }
    .onChange(of: focused) { _, value in
      workspace.focusSearch = value
      if !value {
        selected = nil
        cleared = false
      }
    }
    .onChange(of: workspace.search) {
      cleared = workspace.focusSearch && history && hovering
      selected = nil
      suggestions = []
    }
    .task(id: focused ? workspace.search : "") {
      guard focused, !history else { return }
      let input = workspace.search
      do {
        try await Task.sleep(for: .milliseconds(280))
        let result = try await workspace.player.client.suggestions(for: input)
        if !Task.isCancelled && focused && input == workspace.search { suggestions = result }
      } catch {
        // A failed suggestion request still allows submitting the field.
      }
    }
    .confirmationDialog("Clear search history on this Mac?", isPresented: $clearing) {
      Button("Clear Search History", role: .destructive) {
        selected = nil
        workspace.player.library.clearSearches()
      }
    }
  }

  private var editor: some View {
    @Bindable var workspace = workspace
    return HStack(spacing: 9) {
      Image(systemName: "magnifyingglass").accessibilityHidden(true)
      TextField("", text: $workspace.search)
        .textFieldStyle(.plain)
        .accessibilityLabel("Search YouTube Music")
        .focused($focused)
        .onAppear { focused = workspace.focusSearch }
        .onSubmit { submit(selected) }
        .onKeyPress(.downArrow) { moveSelection(by: 1) }
        .onKeyPress(.upArrow) { moveSelection(by: -1) }
        .onExitCommand {
          workspace.search = ""
          dismiss()
        }
      if !workspace.search.isEmpty {
        Button("Clear", systemImage: "xmark.circle.fill") {
          workspace.search = ""
          workspace.focusSearch = true
        }
        .labelStyle(.iconOnly).buttonStyle(.plain)
      }
    }
    .font(.body)
    .padding(.horizontal, 14)
    .frame(height: controlSize)
    .contentShape(Capsule())
    .onTapGesture { workspace.focusSearch = true }
  }

  private var results: some View {
    VStack(spacing: 4) {
      if history {
        HStack {
          Text("Recent Searches").fontWeight(.semibold).foregroundStyle(ink)
          Spacer()
          Button("Clear Search History") { clearing = true }.foregroundStyle(.primary).fontWeight(
            .medium)
        }
        .font(.callout).padding(.horizontal, 10).frame(height: 28)
      }
      ScrollViewReader { reader in
        ScrollView {
          VStack(spacing: 0) {
            ForEach(items, id: \.self) { item in
              HStack(spacing: 0) {
                Button {
                  submit(item)
                } label: {
                  HStack(spacing: 10) {
                    Image(systemName: history ? "clock" : "magnifyingglass")
                      .foregroundStyle(ink).frame(width: 16)
                    Text(verbatim: item).lineLimit(1)
                    Spacer(minLength: 4)
                    if selected == item { Image(systemName: "return").foregroundStyle(ink) }
                  }
                  .padding(.horizontal, 10).frame(height: 34)
                  .contentShape(Rectangle())
                }
                if history {
                  Button {
                    selected = nil
                    workspace.player.library.removeSearch(item)
                  } label: {
                    Image(systemName: "xmark").font(.caption.weight(.semibold))
                      .foregroundStyle(ink).frame(width: 32, height: 32)
                      .contentShape(Rectangle())
                  }
                  .accessibilityLabel("Remove from Search History")
                  .help("Remove from Search History")
                }
              }
              .background(
                selected == item
                  ? Color.primary.opacity(contrast == .increased ? 0.18 : 0.10) : .clear,
                in: RoundedRectangle(cornerRadius: 10)
              )
              .onHover { if $0 { selected = item } }
              .id(item)
            }
          }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: CGFloat(min(7, items.count)) * 34)
        .onChange(of: selected) { _, value in
          if let value { reader.scrollTo(value) }
        }
      }
    }
    .font(.body).foregroundStyle(.primary).padding(6).frame(width: fieldWidth)
    .controlGlass(in: RoundedRectangle(cornerRadius: 18))
    .background(palette.surface, in: RoundedRectangle(cornerRadius: 18))
    .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
  }

  private func dismiss() {
    cleared = false
    selected = nil
    focused = false
    workspace.focusSearch = false
  }

  private func submit(_ value: String?) {
    if let value, items.contains(value) { workspace.search = value }
    workspace.submit()
  }

  private func moveSelection(by delta: Int) -> KeyPress.Result {
    guard !items.isEmpty else { return .ignored }
    let index = selected.flatMap { items.firstIndex(of: $0) }
    let next = (index ?? (delta > 0 ? -1 : items.count)) + delta
    selected = items.indices.contains(next) ? items[next] : nil
    return .handled
  }
}

// Observe presses before SwiftUI dispatches them, keeping the target's first click.
private struct SearchRegion: NSViewRepresentable {
  let dismiss: () -> Void

  final class Region: NSView {
    var monitor: Any?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }

  func makeNSView(context: Context) -> Region {
    let region = Region()
    region.monitor = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    ) { [weak region] event in
      guard let region, let window = region.window, window === event.window,
        !region.bounds.contains(region.convert(event.locationInWindow, from: nil))
      else { return event }
      dismiss()
      window.makeFirstResponder(nil)
      return event
    }
    return region
  }

  func updateNSView(_ view: Region, context: Context) {}

  static func dismantleNSView(_ view: Region, coordinator: ()) {
    if let monitor = view.monitor { NSEvent.removeMonitor(monitor) }
  }
}
