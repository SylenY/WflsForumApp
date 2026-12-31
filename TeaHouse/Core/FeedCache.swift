import Foundation

struct FeedKey: Hashable {
  let session: UUID
  let revision: Int
  let board: String
  let search: String
  let sort: String
  let following: Bool
}

struct FeedPage {
  private(set) var topics: [Topic] = []
  private(set) var offset = 0
  private(set) var more = false
  private(set) var refreshed = Date.distantPast

  mutating func apply(_ doc: Document, reset: Bool, now: Date = Date()) {
    let items = doc.topics
    if reset {
      topics = []
      offset = 0
      refreshed = now
    }
    var seen = Set(topics.map(\.id))
    topics += items.filter { seen.insert($0.id).inserted }
    offset += items.count
    more = doc.more && !items.isEmpty
  }
  func isFresh(at now: Date = Date()) -> Bool {
    (0..<120).contains(now.timeIntervalSince(refreshed))
  }
}

// Owned by one Account. Never persist search terms or private board data to disk.
struct FeedCache {
  private var pages: [FeedKey: FeedPage] = [:]
  subscript(key: FeedKey) -> FeedPage? {
    get { pages[key] }
    set {
      pages[key] = newValue
      if pages.count > 12, let oldest = pages.min(by: { $0.value.refreshed < $1.value.refreshed }) {
        pages.removeValue(forKey: oldest.key)
      }
    }
  }
}
