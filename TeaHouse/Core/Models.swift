import Foundation

typealias JSON = [String: Any]
extension Dictionary where Key == String, Value == Any {
  var identifier: String { string("id") }
  func string(_ key: String) -> String {
    self[key] as? String ?? (self[key] as? NSNumber)?.stringValue ?? ""
  }
  func flag(_ key: String) -> Bool { self[key] as? Bool ?? false }
  func obj(_ key: String) -> JSON { self[key] as? JSON ?? [:] }
  func list(_ key: String) -> [JSON] { self[key] as? [JSON] ?? [] }
  func relation(_ name: String) -> JSON { obj("relationships").obj(name) }
  var attrs: JSON { obj("attributes") }
}
extension String {
  var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) }
  var isoDate: Date? {
    (try? Date(self, strategy: .iso8601)) ?? (try? Date(self, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .colon)))
  }
  var secureURL: URL? {
    guard let u = URL(string: self), u.scheme == "https", u.host != nil else { return nil }
    return u
  }
  var decodedEntities: String {
    var s = self
    let re = try! NSRegularExpression(pattern: #"&#(x[\da-fA-F]+|\d+);"#)
    for match in re.matches(in: self, range: NSRange(startIndex..., in: self)).reversed() {
      guard let r = Range(match.range(at: 1), in: self), let all = Range(match.range, in: s) else {
        continue
      }
      let token = self[r]
      let hex = token.hasPrefix("x")
      if let value = UInt32(hex ? token.dropFirst() : token, radix: hex ? 16 : 10),
        let scalar = UnicodeScalar(value)
      {
        s.replaceSubrange(all, with: String(scalar))
      }
    }
    for (a, b) in [
      ("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"),
      ("&amp;", "&"),
    ] { s = s.replacingOccurrences(of: a, with: b) }
    return s
  }
  func regex(_ pattern: String, _ value: String) -> String {
    replacingOccurrences(of: pattern, with: value, options: .regularExpression)
  }
  var plain: String {
    regex(#"(?is)<img[^>]*class="[^"]*emoji[^"]*"[^>]*alt="([^"]*)"[^>]*>"#, "$1")
      .regex(#"(?i)<li\b[^>]*>"#, "• ").regex(
        #"(?i)<(?:br\s*/?|/p|/li|/blockquote|/h[1-6]|/div)>"#, "\n"
      )
      .regex(#"<[^>]+>"#, "").regex(#"\n{3,}"#, "\n\n").decodedEntities.clean
  }
}
struct TeaError: LocalizedError {
  let message: String
  init(_ text: String) { message = text }
  var errorDescription: String? { message }
}
struct Member: Identifiable, Hashable {
  let id: String, name: String, avatar: URL?, verified: Bool, admin: Bool, points: String,
    posts: String, topics: String
  init(_ data: JSON) {
    let a = data.attrs
    id = data.string("id")
    name = a.string("displayName").isEmpty ? a.string("username") : a.string("displayName")
    avatar = a.string("avatarUrl").secureURL
    verified = a.flag("wflsVerified")
    admin = a.flag("isAdmin")
    points = a.string("points")
    posts = a.string("commentCount")
    topics = a.string("discussionCount")
  }
}
struct Board: Identifiable, Hashable {
  let id: String, name: String, slug: String, canPost: Bool, canAdd: Bool, primary: Bool, taggable: Bool
  init(_ data: JSON) {
    let a = data.attrs
    id = data.string("id")
    name = a.string("name")
    slug = a.string("slug")
    primary = a.flag("isPrimary")
    taggable = a.flag("canAddToDiscussion")
    canAdd = !primary && taggable
    canPost = a.flag("isPrimary") && a.flag("canStartDiscussion")
  }
  var symbol: String {
    [
      "general": "bubble.left.and.bubble.right", "clubs": "person.3", "study": "books.vertical",
      "campus": "building.columns", "lost-and-found": "key", "meta": "megaphone",
      "anonymous": "theatermasks", "art": "paintbrush", "forBeginners": "leaf",
    ][slug] ?? "number"
  }
}
struct Document {
  let raw: JSON
  private var included = [String: JSON]()
  init(_ raw: JSON) {
    self.raw = raw
    for item in raw.list("included") {
      included[item.string("type") + ":" + item.string("id")] = item
    }
  }
  func resource(_ ref: JSON) -> JSON? { included[ref.string("type") + ":" + ref.string("id")] }
  func user(_ item: JSON, _ key: String = "user") -> Member? {
    resource(item.relation(key).obj("data")).map(Member.init)
  }
  func related(_ item: JSON, _ key: String) -> [JSON] {
    item.relation(key).list("data").compactMap(resource)
  }
  var actorPreferences: JSON {
    let ref = raw.obj("data").relation("actor").obj("data")
    return resource(ref)?.attrs.obj("preferences") ?? [:]
  }
  var actor: Member? { user(raw.obj("data"), "actor") }
  var more: Bool { raw.obj("links")["next"] is String }
  var nextPage: [String: String]? {
    guard let items = URLComponents(string: raw.obj("links").string("next"))?.queryItems else { return nil }
    var result = [String: String]()
    for item in items where item.name.hasPrefix("page[") && item.name.hasSuffix("]") {
      result[item.name] = item.value
    }
    return result.isEmpty ? nil : result
  }
  var topics: [Topic] {
    (raw["data"] as? [JSON] ?? [raw.obj("data")]).filter { !$0.string("id").isEmpty }.map { item in
      let a = item.attrs
      let boards = item.relation("tags").list("data").compactMap(resource).map(Board.init)
      let preview = a.string("firstPostExcerpt")
      return Topic(
        id: item.string("id"), title: a.string("title"), slug: a.string("slug"), author: user(item),
        boards: boards, excerpt: preview.decodedEntities,
        comments: max(0, (a["commentCount"] as? Int ?? 1) - 1), pinned: a.flag("isSticky"),
        locked: a.flag("isLocked"), canReply: a.flag("canReply"), time: a.string("lastPostedAt"),
        controls: TopicControls(a))
    }
  }
  var posts: [Post] {
    raw.list("data").filter { $0.attrs.string("contentType") == "comment" }.map {
      Post($0, author: user($0), polls: related($0, "polls").map { Poll($0, self) })
    }
  }
}
struct Topic: Identifiable, Hashable {
  let id: String, title: String, slug: String, author: Member?, boards: [Board], excerpt: String,
    comments: Int, pinned: Bool, locked: Bool, canReply: Bool, time: String
  var controls: TopicControls
  var link: URL {
    Client.forum.appendingPathComponent("d").appendingPathComponent(slug.isEmpty ? id : slug)
  }
}
struct TopicControls: Hashable {
  let allowed: Set<String>, subscription: String, hidden: Bool, last: Int, scope: String
  init(_ a: JSON) {
    allowed = Set(
      ["canRename", "canHide", "canDelete", "canSticky", "canLock", "canTag", "canStartPoll", "canViewWhoTypes"].filter
      { a.flag($0) })
    subscription = a.string("subscription")
    hidden = a.flag("isHidden")
    last = a["lastPostNumber"] as? Int ?? 0
    scope = a.string("stickyScope")
  }
}
struct PollDraft {
  var question = "", subtitle = "", options = ["", ""], shared = false, change = true,
    maximum = 1, timed = false, end = Date().addingTimeInterval(86400), hideVotes = false,
    image = "", imageAlt = ""
  var optionIDs: [Int: String] = [:], optionImages: [Int: String] = [:]
  var editing = false
  init() {}
  init(_ poll: Poll) {
    let a = poll.attributes
    editing = true
    question = a.string("question"); subtitle = a.string("subtitle")
    options = poll.options.map { $0.attrs.string("answer") }
    while options.count < 2 { options.append("") }
    for (i, row) in poll.options.enumerated() {
      optionIDs[i] = row.string("id")
      let attrs = row.attrs
      let value = attrs.string("imageUrl")
      optionImages[i] = attrs.flag("isImageUpload") ? (URL(string: value)?.lastPathComponent ?? value) : value
    }
    shared = a.flag("publicPoll"); change = a.flag("allowChangeVote")
    maximum = min(max(1, poll.maximum), options.count)
    hideVotes = a.flag("hideVotes"); image = a.string("image"); imageAlt = a.string("imageAlt")
    if let date = a.string("endDate").isoDate {
      timed = true; end = date
    }
  }
  mutating func removeOption(_ i: Int) {
    options.remove(at: i)
    func shifted(_ map: [Int: String]) -> [Int: String] {
      Dictionary(uniqueKeysWithValues: map.filter { $0.key != i }.map { ($0.key > i ? $0.key - 1 : $0.key, $0.value) })
    }
    optionIDs = shifted(optionIDs); optionImages = shifted(optionImages)
    maximum = min(maximum, options.count)
  }
  var valid: Bool {
    !question.clean.isEmpty && options.count >= 2
      && options.allSatisfy { (1...255).contains($0.clean.unicodeScalars.count) }
      && Set(options.map(\.clean)).count == options.count && (editing || !timed || end > Date())
  }
  var attrs: JSON {
    let entries: [JSON] = options.enumerated().map { i, value in
      var attributes: JSON = ["answer": value.clean]
      if let image = optionImages[i], !image.isEmpty { attributes["imageUrl"] = image }
      guard editing else { return attributes }
      var option: JSON = ["attributes": attributes]
      if let id = optionIDs[i] { option["id"] = id }
      return option
    }
    var attrs: JSON = [
      "question": question.clean, "subtitle": subtitle.clean, "options": entries,
      "publicPoll": shared, "allowChangeVote": change, "maxVotes": maximum,
      "allowMultipleVotes": maximum > 1, "hideVotes": hideVotes,
      "pollImage": image, "imageAlt": imageAlt.clean,
    ]
    if !editing {
      for key in ["subtitle", "pollImage", "imageAlt"] where attrs.string(key).isEmpty { attrs.removeValue(forKey: key) }
    }
    if timed, end > Date() { attrs["endDate"] = end.ISO8601Format() }
    else if editing && !timed { attrs["endDate"] = false }
    return attrs
  }
  func payload(group: String?, asDraft: Bool) -> JSON {
    var attributes = attrs
    attributes["isDraft"] = asDraft
    var row: JSON = ["type": "polls", "attributes": attributes]
    if let group { row["relationships"] = Self.groupRelationship(group) }
    return ["data": row]
  }
  static func groupRelationship(_ id: String) -> JSON {
    ["pollGroup": ["data": ["type": "poll_groups", "id": id]]]
  }
}
struct Poll: Identifiable {
  let id: String, attributes: JSON, options: [JSON], selected: Set<String>, maximum: Int
  init(_ row: JSON, _ doc: Document) {
    id = row.string("id")
    attributes = row.attrs
    options = doc.related(row, "options")
    selected = Set(doc.related(row, "myVotes").map { $0.attrs.string("optionId") })
    let limit = row.attrs["maxVotes"] as? Int ?? 0
    maximum = row.attrs.flag("allowMultipleVotes") ? (limit > 0 ? limit : options.count) : 1
  }
}
struct Post: Identifiable {
  let id: String, number: String, author: Member?, body: String, time: String, likes: Int,
    images: [URL], links: [URL]
  let attrs: JSON, likedBy: Set<String>, polls: [Poll]
  init(_ item: JSON, author: Member?, polls: [Poll] = []) {
    attrs = item.attrs
    self.polls = polls
    likedBy = Set(item.relation("likes").list("data").map { $0.string("id") })
    let a = item.attrs
    let html = a.string("contentHtml")
    id = item.string("id")
    number = a.string("number")
    self.author = author
    body = html.plain
    time = a.string("createdAt")
    likes = a["likesCount"] as? Int ?? 0
    var photos = [URL]()
    var urls = [URL]()
    let re = try! NSRegularExpression(
      pattern: #"(?i)<(img|a)\b[^>]*?\s(?:src|href)="([^"]+)"[^>]*>"#)
    for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
      let source = html as NSString
      let tag = source.substring(with: m.range)
      let target = source.substring(with: m.range(at: 2)).decodedEntities
      guard let url = URL(string: target, relativeTo: Client.forum)?.absoluteURL,
        url.scheme == "https"
      else { continue }
      if source.substring(with: m.range(at: 1)) == "img" {
        if !tag.contains("emoji") { photos.append(url) }
      } else if !urls.contains(url) {
        urls.append(url)
      }
    }
    images = photos
    links = urls.filter { !photos.contains($0) }
  }
}
struct Conversation: Identifiable, Decodable {
  let id: Int
  let title: String
}
struct Reference: Decodable, Hashable {
  let title: String?, url: String?, number: Int?
  var label: String { title ?? url ?? "参考资料" }
}
struct Attachment: Identifiable, Decodable, Hashable {
  let id: Int, filename: String, size: Int
}
struct DraftFile: Identifiable {
  let id = UUID()
  let filename: String, data: Data
  static func read(_ url: URL) async throws -> DraftFile {
    guard
      ["jpg", "jpeg", "webp", "png", "pdf", "txt", "md"].contains(url.pathExtension.lowercased())
    else { throw TeaError("支持 JPG、PNG、WebP、PDF、TXT 和 Markdown 文件") }
    return try DraftFile(
      filename: url.lastPathComponent, data: Client.readFile(url, limit: 10 * 1_048_576))
  }
}
struct Message: Identifiable {
  let id = UUID(), mine: Bool
  var text: String, refs: [Reference] = []
  var attachments: [Attachment] = []
}
struct StreamEvent: Decodable {
  let type: String, text: String?, error: String?, conversation_id: Int?, title: String?,
    chars: Int?, sources: [Reference]?, quota_remaining: Int?
}
struct Turn {
  var id: Int?, title: String?, remaining: Int?, complete = false
  var message = Message(mine: false, text: "")
  mutating func receive(_ line: String) throws {
    guard line.hasPrefix("data:") else { return }
    let e = try JSONDecoder().decode(StreamEvent.self, from: Data(line.dropFirst(5).utf8))
    switch e.type {
    case "meta":
      id = e.conversation_id
      title = e.title
    case "delta": message.text += e.text ?? ""
    case "discard":
      message.text = String(
        String.UnicodeScalarView(message.text.unicodeScalars.dropLast(max(0, e.chars ?? 0))))
    case "sources": message.refs = e.sources ?? []
    case "done":
      complete = true
      remaining = e.quota_remaining
    case "error": throw TeaError(e.error ?? "说书人暂时无法回答")
    default: break
    }
  }
}
