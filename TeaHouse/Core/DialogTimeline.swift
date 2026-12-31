import Foundation

struct DirectMessage: Identifiable {
  let id: String, number: Int, text: String, senderID: String, sender: Member?, date: Date?,
    canDelete: Bool
  init(_ item: JSON, in doc: Document) {
    id = item.identifier
    number = Int(item.attrs.string("number")) ?? Int(id) ?? 0
    text = item.attrs.string("contentHtml").plain
    senderID = item.relation("user").obj("data").identifier
    sender = doc.user(item)
    date = item.attrs.string("createdAt").isoDate
    canDelete = item.attrs.flag("canDelete")
  }
}

struct DialogTimeline {
  private(set) var rows = [DirectMessage]()
  private(set) var next: [String: String]?
  mutating func remove(_ id: String) {
    rows.removeAll { $0.id == id }
    if next?["page[offset]"] != nil { next?["page[offset]"] = String(rows.count) }
  }
  mutating func merge(_ doc: Document, older: Bool) {
    let page = doc.raw.list("data").map { DirectMessage($0, in: doc) }
    var seen = Set<String>()
    if !older {
      // Preserve earlier pages only when the new window overlaps them without a gap.
      let incoming = Set(page.map(\.id))
      if doc.nextPage != nil, let first = page.map(\.number).min(),
        rows.contains(where: { incoming.contains($0.id) })
      {
        rows.removeAll { $0.number >= first }
      } else {
        rows.removeAll()
      }
    }
    let retained = !rows.isEmpty && !older
    rows = (page + rows).filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
      .sorted { $0.number < $1.number }
    if !retained { next = page.isEmpty || (older && doc.nextPage == next) ? nil : doc.nextPage }
    if next?["page[offset]"] != nil { next?["page[offset]"] = String(rows.count) }
  }
}
