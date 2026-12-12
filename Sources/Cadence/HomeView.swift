import Music
import SwiftUI

struct HomeView: View {
  @Environment(Workspace.self) private var workspace
  var body: some View {
    @Bindable var workspace = workspace
    let signedIn = workspace.account.connected
    VStack(alignment: .leading, spacing: 0) {
      if signedIn {
        Picker("Home", selection: $workspace.forYou) {
          Text("Home").tag(false)
          Text("For You").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .padding(.horizontal, 28).padding(.top, 22)
      }
      if signedIn && workspace.forYou {
        RecommendationView().id(workspace.reload)
      } else {
        CatalogView(request: .home)
      }
    }
  }
}

private struct RecommendationView: View {
  @Environment(Workspace.self) private var workspace
  @Environment(\.palette) private var palette
  @State private var reader = RecommendationReader()
  @State private var shelves: [Shelf] = []
  @State private var loading: Int? = 0
  @State private var next: Int?
  @State private var error: String?

  var body: some View {
    GeometryReader { geometry in
      let width = max(1, geometry.size.width - 56)
      ScrollView {
        LazyVStack(alignment: .leading, spacing: palette.theme == .spotify ? 21 : 27) {
          ForEach(shelves.indices, id: \.self) { index in
            ShelfView(shelf: shelves[index], width: width).equatable()
          }
          if let error {
            VStack(spacing: 10) {
              Text(verbatim: error).foregroundStyle(.secondary)
              Button("Retry") { workspace.refresh() }
            }.frame(maxWidth: .infinity)
          } else if loading != nil {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 40)
          } else if let next {
            Color.clear.frame(height: 1).id(next).onAppear { loading = next }
          } else if shelves.isEmpty {
            ContentUnavailableView("No results", systemImage: "music.note.list")
          }
        }
        .frame(width: width, alignment: .leading)
        .padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 32)
      }
    }
    .task(id: loading) {
      guard let loading else { return }
      do {
        let batch = try await reader.read(from: loading, store: workspace.account.store)
        try Task.checkCancellation()
        shelves.append(contentsOf: batch.shelves)
        next = batch.next
        self.loading = nil
      } catch {
        guard !Task.isCancelled else { return }
        reader.close()
        if case LoginFailure.signedOut = error { workspace.account.sessionExpired() }
        self.error = error.localizedDescription
        self.loading = nil
      }
    }
    .onDisappear { reader.close() }
  }
}
