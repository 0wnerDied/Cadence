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
        LibraryFeedView(source: .recommendations).id(workspace.reload)
      } else {
        CatalogView(request: .home)
      }
    }
  }
}
