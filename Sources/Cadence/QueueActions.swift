import Playback
import SwiftUI

struct QueueOptions: View {
  let insert: (Player.QueuePosition) -> Void

  var body: some View {
    Button("Add to End of Queue", systemImage: "text.append") { insert(.end) }
    Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { insert(.next) }
  }
}

struct QueueNotice: Identifiable {
  let id = UUID()
  let position: Player.QueuePosition
  let count: Int
  let queueID: UUID
}

struct QueueConfirmation: View {
  @Environment(Workspace.self) private var workspace
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let notice = workspace.queueNotice
    Group {
      if let notice, notice.queueID == workspace.player.queueID {
        HStack(spacing: 8) {
          Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
          switch notice.position {
          case .end: Text("Added to Queue · \(notice.count)")
          case .next: Text("Playing Next · \(notice.count)")
          }
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 16).padding(.vertical, 10)
        .controlSurface(.floating)
        .padding(.bottom, 102)
        .allowsHitTesting(false)
        .task(id: notice.id) {
          try? await Task.sleep(for: .seconds(2))
          if !Task.isCancelled && workspace.queueNotice?.id == notice.id {
            workspace.queueNotice = nil
          }
        }
      }
    }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: notice?.id)
  }
}
