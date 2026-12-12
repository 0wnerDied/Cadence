import Foundation
import Music

struct PlaybackSnapshot: Codable {
  let queue: [Track]
  let index: Int
  let order: [Int]
  let shuffle: Bool
  let loop: Loop
  let volume: Double
  let elapsed: Double
  let duration: Double

  @MainActor init(_ player: Player) {
    queue = player.queue
    index = player.index
    order = player.playOrder
    shuffle = player.shuffle
    loop = player.loop
    volume = player.volume
    duration = player.timeline.duration
    elapsed = player.phase == .ended ? 0 : min(duration, player.timeline.elapsed)
  }

  var valid: Bool {
    guard (0...1).contains(volume),
      (0...Double(Int32.max)).contains(duration), (0...duration).contains(elapsed),
      queue.indices.contains(index), order.count == queue.count
    else { return false }
    if !shuffle { return order.elementsEqual(queue.indices) }
    return order.allSatisfy(queue.indices.contains) && Set(order).count == queue.count
  }
}
