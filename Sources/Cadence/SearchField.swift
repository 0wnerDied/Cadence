import SwiftUI

struct SearchField: View {
  @Environment(Workspace.self) private var workspace
  @Environment(\.palette) private var palette
  @FocusState private var focused: Bool
  @State private var suggestions: [String] = []
  @State private var selected: String?
  @State private var clearing = false

  private var history: Bool { workspace.search.isEmpty }
  private var items: [String] {
    history ? workspace.player.library.recentSearches : suggestions
  }

  var body: some View {
    @Bindable var workspace = workspace
    VStack(spacing: 6) {
      HStack(spacing: 9) {
        Image(systemName: "magnifyingglass")
        TextField("Search YouTube Music", text: $workspace.search)
          .textFieldStyle(.plain)
          .foregroundStyle(.primary)
          .focused($focused)
          .onSubmit {
            submit(selected)
          }
          .onKeyPress(.downArrow) { moveSelection(by: 1) }
          .onKeyPress(.upArrow) { moveSelection(by: -1) }
          .onExitCommand {
            workspace.search = ""
            dismiss()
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
      .frame(width: 350, height: 36)
      .controlGlass()
      .overlay(Capsule().stroke(focused ? palette.accent.opacity(0.7) : .clear, lineWidth: 1.5))
      if focused && !items.isEmpty { results }
    }
    .fixedSize(horizontal: false, vertical: true)
    .background {
      if focused { SearchRegion(dismiss: dismiss) }
    }
    .frame(width: 350, height: 36, alignment: .top)
    .onChange(of: workspace.focusSearch) { _, value in focused = value }
    .onChange(of: focused) { _, value in
      workspace.focusSearch = value
      if !value { selected = nil }
    }
    .onChange(of: workspace.search) {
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

  private var results: some View {
    VStack(spacing: 4) {
      if history {
        HStack {
          Text("Recent Searches").fontWeight(.semibold).foregroundStyle(.secondary)
          Spacer()
          Button("Clear Search History") { clearing = true }.foregroundStyle(palette.accent)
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
                      .foregroundStyle(.secondary).frame(width: 16)
                    Text(verbatim: item).lineLimit(1)
                    Spacer(minLength: 4)
                    if selected == item { Image(systemName: "return").foregroundStyle(.secondary) }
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
                      .foregroundStyle(.secondary).frame(width: 32, height: 32)
                      .contentShape(Rectangle())
                  }
                  .accessibilityLabel("Remove from Search History")
                  .help("Remove from Search History")
                }
              }
              .background(
                selected == item ? palette.accent.opacity(0.14) : .clear,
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
    .font(.body).padding(6).frame(width: 350)
    .controlGlass(in: RoundedRectangle(cornerRadius: 18))
    .background(palette.surface.opacity(0.95), in: RoundedRectangle(cornerRadius: 18))
    .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
  }

  private func dismiss() {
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
