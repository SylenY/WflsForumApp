import SwiftUI

@MainActor final class Realtime: ObservableObject {
  @Published private(set) var activeTopics: Set<String> = []
  @Published private(set) var activity = 0
  @Published private(set) var notifications = 0
  @Published private(set) var messages = 0
  @Published private(set) var toast = false
  @Published private(set) var topicUpdates: [String: Int] = [:]
  @Published private(set) var typing: [String: String] = [:]
  private let session = URLSession(configuration: .ephemeral)
  private var socket: URLSessionWebSocketTask?
  private var client: Client?
  private var connection: Task<Void, Never>?
  private var subscriptions = Set<String>()
  private var socketID = ""
  private var expiry: [String: Task<Void, Never>] = [:]
  private var sourceURL: URL?
  private var userID: String?
  private var tags = [String]()
  private var watching: [String: Bool] = [:]
  private var active = false
  private var lastTyped: [String: Date] = [:]
  private var badgeTimeout: Task<Void, Never>?

  func configure(client: Client, attrs: JSON, user: Member?, active: Bool) {
    let url = RealtimeProtocol.url(attrs)
    let tagIDs = (attrs["flarum-realtime.index-typing-tags"] as? [Int] ?? []).map(String.init)
    guard sourceURL != url || self.client !== client || userID != user?.id || self.active != active || tags != tagIDs else { return }
    let switchedAccount = self.client !== client || userID != user?.id
    close()
    if switchedAccount {
      toast = false; notifications = 0; messages = 0
      watching.removeAll(); topicUpdates.removeAll()
    }
    self.client = client; sourceURL = url; userID = user?.id; tags = tagIDs; self.active = active
    guard active, let url else { return }
    connection = Task { [weak self] in
      var delay = 2
      while !Task.isCancelled {
        guard let self else { return }
        await self.connect(url)
        if Task.isCancelled { return }
        do { try await Task.sleep(for: .seconds(delay)) } catch { return }
        delay = min(delay * 2, 24)
      }
    }
  }
  private func close() {
    connection?.cancel(); connection = nil
    socket?.cancel(with: .normalClosure, reason: nil); socket = nil
    socketID = ""; subscriptions.removeAll()
    for task in expiry.values { task.cancel() }
    expiry.removeAll(); activeTopics.removeAll(); typing.removeAll()
  }
  func watch(_ id: String, named: Bool) {
    watching[id] = named
    guard let socket else { return }
    Task {
      await subscribeTyping(id, named: named, on: socket)
    }
  }
  func unwatch(_ id: String) {
    watching.removeValue(forKey: id)
    typing.removeValue(forKey: id)
    guard let socket else { return }
    let channels = [typingChannel(id), typingChannel(id, identified: true)]
    for channel in channels where subscriptions.remove(channel) != nil {
      Task { try? await send("pusher:unsubscribe", ["channel": channel], on: socket) }
    }
  }
  func typed(in id: String) {
    let channel = typingChannel(id)
    guard let socket, subscriptions.contains(channel), Date().timeIntervalSince(lastTyped[id] ?? .distantPast) > 2 else { return }
    lastTyped[id] = Date()
    Task { try? await send("client-typing", ["time": Int(Date().timeIntervalSince1970 * 1_000)], channel: channel, on: socket) }
  }
  func clearToast() { toast = false }
  private func typingChannel(_ id: String, identified: Bool = false) -> String {
    let dialog = id.hasPrefix("dialog:")
    let kind = dialog ? "privateMessageTyping" : "typing"
    return "private-" + kind + (identified ? "Identified=" : "=") + (dialog ? String(id.dropFirst(7)) : id)
  }
  private func subscribeTyping(_ id: String, named: Bool, on task: URLSessionWebSocketTask) async {
    guard watching[id] != nil else { return }
    await subscribe(typingChannel(id), on: task)
    if named && watching[id] == true { await subscribe(typingChannel(id, identified: true), on: task) }
  }

  private func connect(_ url: URL) async {
    let task = session.webSocketTask(with: url)
    task.maximumMessageSize = 1_048_576
    socket = task; socketID = ""; subscriptions.removeAll()
    task.resume()
    let heartbeat = Task {
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(25)) } catch { return }
        task.sendPing { error in if error != nil { task.cancel() } }
      }
    }
    defer {
      heartbeat.cancel(); task.cancel()
      if socket === task { socket = nil; socketID = ""; subscriptions.removeAll() }
    }
    do {
      while !Task.isCancelled {
        let msg = try await task.receive()
        guard socket === task, !Task.isCancelled else { return }
        if case .string(let text) = msg, let frame = RealtimeProtocol.frame(text) {
          await handle(frame.event, frame.channel, frame.data, on: task)
        }
      }
    } catch {}
  }
  private func send(_ event: String, _ data: JSON, channel: String? = nil, on task: URLSessionWebSocketTask) async throws {
    guard socket === task else { return }
    var frame: JSON = ["event": event, "data": data]
    if let channel { frame["channel"] = channel }
    let bytes = try JSONSerialization.data(withJSONObject: frame)
    try await task.send(.string(String(decoding: bytes, as: UTF8.self)))
  }
  private func subscribe(_ channel: String, on task: URLSessionWebSocketTask) async {
    guard socket === task, !socketID.isEmpty, subscriptions.insert(channel).inserted else { return }
    var data: JSON = ["channel": channel]
    if channel.hasPrefix("private-") {
      guard let client, let auth = try? await client.fetch("api/websocket/auth", body: ["socket_id": socketID, "channel_name": channel]).string("auth"), !auth.isEmpty else {
        if socket === task { subscriptions.remove(channel) }
        return
      }
      guard subscriptions.contains(channel), socket === task else { return }
      data["auth"] = auth
    }
    do { try await send("pusher:subscribe", data, on: task) }
    catch { if socket === task { subscriptions.remove(channel) } }
  }
  private func handle(_ event: String, _ channel: String, _ data: JSON, on task: URLSessionWebSocketTask) async {
    switch event {
    case "pusher:connection_established":
      socketID = data.string("socket_id")
      await subscribe(userID.map { "private-user=" + $0 } ?? "public", on: task)
      await subscribe("public-index-typing", on: task)
      for tag in tags { await subscribe("private-index-typing-tag=" + tag, on: task) }
      for (id, named) in watching { await subscribeTyping(id, named: named, on: task) }
    case "pusher:ping": try? await send("pusher:pong", [:], on: task)
    case "pusher:error": task.cancel()
    case "notification" where channel == userID.map({ "private-user=" + $0 }):
      notifications += 1; toast = true
      badgeTimeout?.cancel()
      badgeTimeout = Task { [weak self] in
        do { try await Task.sleep(for: .seconds(10)) } catch { return }
        self?.toast = false
      }
    case #"Flarum\Messages\DialogMessage\Event\Created"# where channel == userID.map({ "private-user=" + $0 }):
      messages += 1
    case "index-typing":
      let id = data.string("id")
      guard !id.isEmpty else { return }
      if data.flag("typing") {
        activeTopics.insert(id)
        schedule("feed-" + id) { [weak self] in self?.activeTopics.remove(id) }
      } else { activeTopics.remove(id); expiry.removeValue(forKey: "feed-" + id)?.cancel() }
    case "client-typing":
      guard let number = channel.split(separator: "=").last.map(String.init) else { return }
      let id = channel.hasPrefix("private-privateMessageTyping") ? "dialog:" + number : number
      guard watching[id] == true else { return }
      if data.string("userId") == userID { return }
      let name = data.string("displayName").isEmpty ? data.string("username") : data.string("displayName")
      typing[id] = name.isEmpty ? (typing[id] ?? "茶友") : name
      schedule("thread-" + id) { [weak self] in self?.typing.removeValue(forKey: id) }
    case "Flarum\\Post\\Event\\Posted", "Flarum\\Discussion\\Event\\Started", "discussionRenamed", "revisedEvent", "postRestored", "postHidden", "postDeleted", "likesMutation", "voted", "discussionLocked", "discussionStickied":
      let resource = data.obj("data")
      let id = resource.string("type") == "discussions" ? resource.identifier : resource.relation("discussion").obj("data").identifier
      if !id.isEmpty { topicUpdates[id, default: 0] += 1 }
      activity += 1
    default: break
    }
  }
  private func schedule(_ key: String, clear: @escaping () -> Void) {
    expiry[key]?.cancel()
    expiry[key] = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(7)) } catch { return }
      clear(); self?.expiry.removeValue(forKey: key)
    }
  }
}
