import Foundation

enum NativeRoute: Equatable {
  case feed, following, story, topic(String, Int?), member(String, String?), board(String), settings
  case notifications, members, dialogs, polls(String?), pollComposer, badges, badge(String), rankings, uploads
  case pollGroups(String?), pollGroupComposer
  case forumAdmin, aiAdmin, confirm(String), reset(String), unsupported

  init(_ url: URL) {
    self = .unsupported
    guard Client.isSite(url), let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
    let encoded = components.percentEncodedPath.split(separator: "/")
    let path = encoded.compactMap { $0.removingPercentEncoding }
    guard path.count == encoded.count, path.allSatisfy({
      !$0.contains("/") && !$0.contains("\\") && $0 != "." && $0 != ".." && !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }) else { return }
    if url.host == Client.ai.host {
      if path.isEmpty { self = .story }
      if path == ["admin"] { self = .aiAdmin }
      return
    }
    guard let head = path.first else { self = .feed; return }
    switch (head, path.count) {
    case ("d", 2), ("d", 3):
      let post = path.count == 3 ? Int(path[2]) : nil
      guard path.count == 2 || (post ?? 0) > 0 else { return }
      self = .topic(path[1], post)
    case ("u", 2), ("u", 3): self = .member(path[1], path.count == 3 ? path[2] : nil)
    case ("t", 2): self = .board(path[1])
    case ("all", 1), ("tags", 1): self = .feed
    case ("following", 1): self = .following
    case ("settings", 1): self = .settings
    case ("notifications", 1): self = .notifications
    case ("users", 1): self = .members
    case ("messages", 1): self = .dialogs
    case ("polls", 1): self = .polls(nil)
    case ("polls", 2) where path[1] == "all": self = .polls(nil)
    case ("polls", 2) where path[1] == "groups": self = .pollGroups(nil)
    case ("polls", 3) where path[1] == "groups" && path[2] == "composer": self = .pollGroupComposer
    case ("polls", 3) where path[1] == "groups" && Self.isPositiveID(path[2]): self = .pollGroups(path[2])
    case ("polls", 2) where path[1] == "composer": self = .pollComposer
    case ("polls", 2) where Self.isPositiveID(path[1]): self = .polls(path[1])
    case ("polls", 3) where path[1] == "view" && Self.isPositiveID(path[2]): self = .polls(path[2])
    case ("badges", 1): self = .badges
    case ("badges", 2): self = .badge(path[1])
    case ("rankings", 1): self = .rankings
    case ("uploads", 1): self = .uploads
    case ("admin", 1): self = .forumAdmin
    case ("confirm", 2): self = .confirm(path[1])
    case ("reset", 2): self = .reset(path[1])
    default: break
    }
  }

  private static func isPositiveID(_ value: String) -> Bool {
    value.allSatisfy { $0.isASCII && $0.isNumber } && (Int(value) ?? 0) > 0
  }
}
