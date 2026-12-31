import Foundation

// Entirely local protocol. No user accounts, persistent cookies or production writes.
final class Fixture: URLProtocol {
  private static let lock = NSLock()
  private static var sent = false
  private static var feedRequests = 0
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let url = request.url!
    let path = url.path
    let ai = url.host == Client.ai.host
    let post = request.httpMethod == "POST"
    if ai { precondition(request.value(forHTTPHeaderField: "X-Wiki-AI") == "1") }
    let method = request.httpMethod ?? "GET"
    if method != "GET" {
      precondition(request.value(forHTTPHeaderField: "Origin") == "https://" + url.host!)
    }
    if method != "GET" && !ai {
      precondition(request.value(forHTTPHeaderField: "X-CSRF-Token") == "sample")
    }
    var headers = ["Content-Type": "application/json", "X-CSRF-Token": "sample"]
    var status = 200
    var body = "{}"
    switch path {
    case "/api":
      body =
        #"{"data":{"attributes":{"canStartPolls":true,"discussionPollsEnabled":true,"canModerateVerification":true,"canConfigureSeo":true,"canViewBadges":true,"canViewUserBadges":true,"fof-upload.canUpload":true},"relationships":{"actor":{"data":{"type":"users","id":"42"}}}},"included":[{"type":"users","id":"42","attributes":{"displayName":"测试","isAdmin":true,"wflsVerified":true}}]}"#
    case "/api/discussions" where !post:
      let count = Self.lock.withLock { Self.feedRequests += 1; return Self.feedRequests }
      body =
        #"{"data":[{"id":"7","attributes":{"title":"本地测试讨论","canReply":true,"canRename":true,"canLock":true,"canSticky":true,"canHide":true,"canTag":true,"commentCount":1}}]}"#
      body = body.replacingOccurrences(of: "本地测试讨论", with: "本地测试讨论 · 请求 \(count)")
    case "/api/posts" where !post:
      body =
        #"{"data":[{"id":"12","attributes":{"contentType":"comment","number":1,"contentHtml":"<p>本地测试正文</p>","canLike":true,"canVote":true,"canEdit":true,"canFlag":true,"content":"本地测试正文"},"relationships":{"polls":{"data":[{"type":"polls","id":"1"}]}}}],"included":[{"id":"1","type":"polls","attributes":{"question":"选哪种茶？","canVote":true},"relationships":{"options":{"data":[{"type":"poll_options","id":"2"},{"type":"poll_options","id":"3"}]}}},{"type":"poll_options","id":"2","attributes":{"answer":"红茶"}},{"type":"poll_options","id":"3","attributes":{"answer":"绿茶"}}]}"#
    case "/login", "/api/discussions", "/api/posts":
      precondition(post)
      body = #"{"data":{"id":"7"}}"#
    case "/api/tags":
      body =
        #"{"data":[{"id":"8","attributes":{"name":"匿名","slug":"anonymous","canStartDiscussion":true,"canAddToDiscussion":true,"isPrimary":true}}]}"#
    case "/api/posts/12" where method == "GET":
      body =
        #"{"data":{"id":"12","attributes":{"contentType":"comment","canLike":true,"likesCount":1,"contentHtml":"<p>本地测试正文</p>","number":1},"relationships":{"likes":{"data":[{"type":"users","id":"42"}]}}}}"#
    case "/api/posts/12", "/api/notifications/4":
      precondition(method == "PATCH")
      body = #"{"data":{"id":"12"}}"#
    case "/api/posts/13":
      precondition(method == "DELETE")
      status = 204
      body = ""
    case "/api/discussions/7":
      body =
        #"{"data":{"id":"7","attributes":{"title":"本地测试讨论","canReply":true,"subscription":"follow"}}}"#
    case "/api/polls/1/votes":
      precondition(method == "PATCH")
      body =
        #"{"data":{"id":"1","attributes":{"question":"选哪种茶？","hasEnded":true},"relationships":{"options":{"data":[{"type":"poll_options","id":"2"}]}}},"included":[{"type":"poll_options","id":"2","attributes":{"answer":"红茶","voteCount":1}}]}"#
    case "/api/flags", "/register":
      precondition(post)
      status = 201
      body = #"{"data":{"id":"42"}}"#
    case "/api/forgot", "/api/notifications/read", "/api/dialogs/read":
      precondition(post)
      status = 204
      body = ""
    case "/api/notifications":
      body = #"{"data":[{"id":"4","attributes":{"contentType":"postLiked","isRead":false}}]}"#
    case "/admin":
      headers["Content-Type"] = "text/html"
      body = #"<script id="flarum-json-payload" type="application/json">{"settings":{"extensions_enabled":"[\"fof-upload\",\"fof-seo\",\"fof-badges\"]","forum_title":"离线茶馆"},"permissions":{"viewForum":["2",3]},"extensions":{"fof-upload":{},"fof-seo":{},"fof-badges":{}},"queueDriver":"sync","announcementsDisabled":true}</script>"#
    case "/api/seo_meta/discussions-7":
      body = #"{"data":{"id":"1","attributes":{"title":"测试主题","autoUpdateData":true,"openGraphImageSource":"auto"}}}"#
    case "/api/seo_meta/1":
      precondition(method == "PATCH")
    case "/api/extension-bisect":
      precondition(post)
      body = #"{"stepsLeft":2,"relevantEnabled":["fof-upload"],"relevantDisabled":["fof-seo"],"extension":null}"#
    case "/api/websocket/auth":
      precondition(post)
      body = #"{"auth":"fixture:auth"}"#
    case "/api/files":
      body = #"{"data":[{"id":"3","type":"files","attributes":{"baseName":"sample.txt","humanSize":"3 B","url":"https://forum.wflswiki.com/assets/sample.txt","bbcode":"[file]sample.txt[/file]"}}]}"#
    case "/api/user-badges/7/toggle":
      precondition(post)
      body = #"{"is_primary":true,"show_on_card":true}"#
    case "/api/badges":
      body = #"{"data":[{"id":"5","type":"badges","attributes":{"name":"测试徽章","description":"徽章说明","isActive":true}}]}"#
    case "/api/user-badges":
      body = #"{"data":[{"id":"7","type":"user-badges","attributes":{"isPrimary":false,"showOnCard":true,"grantedBy":"manual"},"relationships":{"badge":{"data":{"id":"5","type":"badges"}}}}],"included":[{"id":"5","type":"badges","attributes":{"name":"测试徽章"}}]}"#
    case "/api/users/42":
      body =
        #"{"data":{"id":"42","attributes":{"username":"测试","displayName":"测试","email":"sample@example.org","wflsVerified":true,"wflsRealName":"测试同学","wflsEnrollmentYear":2025,"wflsClass":"一班","canEditNickname":true,"canEditBio":true,"fof-upload-accessSharedFiles":true,"fof-upload-uploadSharedFiles":true,"preferences":{"discloseOnline":true,"followAfterReply":false}}}}"#
    case "/api/dialogs":
      body = #"{"data":[{"id":"8","attributes":{"title":"测试对话","canSendMessage":true,"unreadCount":1,"lastMessageAt":"2026-12-30T00:11:00Z"},"relationships":{"users":{"data":[{"type":"users","id":"25"}]},"lastMessage":{"data":{"type":"dialog-messages","id":"3"}}}}],"included":[{"type":"users","id":"25","attributes":{"displayName":"小茶"}},{"type":"dialog-messages","id":"3","attributes":{"contentHtml":"那就图书馆见！"}}]}"#
    case "/api/dialogs/8": body = #"{"data":{"id":"8","attributes":{"canSendMessage":true}}}"#
    case "/api/dialog-messages/4" where method == "DELETE":
      Self.lock.withLock { Self.sent = false }
      status = 204
      body = ""
    case "/api/dialog-messages" where post:
      Self.lock.withLock { Self.sent = true }
      body = #"{"data":{"id":"4","relationships":{"dialog":{"data":{"id":"8","type":"dialogs"}}}}}"#
    case "/api/dialog-messages":
      body = #"{"data":[{"id":"3","attributes":{"number":3,"createdAt":"2026-12-30T00:11:00Z","contentHtml":"那就图书馆见！"},"relationships":{"user":{"data":{"type":"users","id":"25"}}}},{"id":"2","attributes":{"number":2,"createdAt":"2026-12-30T00:10:00Z","contentHtml":"好啊，我带上笔记。","canDelete":true},"relationships":{"user":{"data":{"type":"users","id":"42"}}}},{"id":"1","attributes":{"number":1,"createdAt":"2026-12-30T00:09:00Z","contentHtml":"<p>你好，茶友</p>"},"relationships":{"user":{"data":{"type":"users","id":"25"}}}}],"included":[{"type":"users","id":"25","attributes":{"displayName":"小茶"}}]}"#
      if Self.lock.withLock({ Self.sent }) {
        let reply = #"{"id":"4","attributes":{"number":4,"createdAt":"2026-12-30T00:12:00Z","contentHtml":"收到！","canDelete":true},"relationships":{"user":{"data":{"type":"users","id":"42"}}}},"#
        body = body.replacingOccurrences(of: #""data":[{"id":"3""#, with: #""data":["# + reply + #"{"id":"3""#)
      }
    case "/api/wfls-verification/pending", "/api/users": body = #"{"data":[]}"#
    case "/api/examples":
      body = #"{"examples":[{"text":"今天读什么？"},{"text":"帮我整理大纲"},{"text":"推荐一个词条"}]}"#
    case "/api/conversations/6" where method == "PATCH":
      body = #"{"conversation":{"id":6,"title":"新标题"}}"#
    case "/api/conversations/6" where method == "DELETE",
      "/api/conversations" where method == "DELETE":
      body = #"{"ok":true,"deleted":1}"#
    case "/api/upload":
      precondition(post)
      body = #"{"attachment":{"id":3,"filename":"sample.txt","size":3}}"#
    case "/api/attachments/3": body = "abc"
    case "/api/fof/upload":
      precondition(
        post && request.value(forHTTPHeaderField: "Content-Type")!.hasPrefix("multipart/form-data"))
      body = #"{"data":[{"attributes":{"bbcode":"[file]sample.txt[/file]"}}]}"#
    case "/api/me": body = #"{"logged_in":true,"quota":{"remaining":123}}"#
    case "/api/conversations": body = #"{"conversations":[{"id":6,"title":"词条"}]}"#
    case "/api/conversations/6":
      body =
        #"{"messages":[{"role":"user","content":"查什么"},{"role":"assistant","content":"行内公式 $x^2+y^2=z^2$，以及分式和根号。\n$$\\frac{1}{2}+\\sqrt{x}$$\n代码 `$x$` 和 **粗体**。","sources":{"sources":[{"title":"例子","number":1}]}}]}"#
    case "/api/chat":
      precondition(post)
      headers["Content-Type"] = "text/event-stream; charset=utf-8"
      body = """
        : heartbeat

        data: {"type":"meta","conversation_id":6,"title":"词条"}

        data: {"type":"delta","text":"初稿🍵"}

        data: {"type":"discard","chars":3}

        data: {"type":"delta","text":"茶馆"}

        data: {"type":"sources","sources":[{"title":"示例","number":1}]}

        data: {"type":"done","quota_remaining":98}

        """
    default:
      status = 403
      body = #"{"error":"禁止访问"}"#
    }
    client?.urlProtocol(
      self,
      didReceive: HTTPURLResponse(
        url: url, statusCode: status, httpVersion: nil, headerFields: headers)!,
      cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(body.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}
@main struct Checks {
  @MainActor static func main() async throws {
    precondition(Document(["data": JSON()]).actor == nil)
    let student = Document(["data": ["relationships": ["actor": ["data": ["type":"users", "id":"18"]]]],
      "included": [["type":"users", "id":"18", "attributes":["displayName":"普通用户", "isAdmin":false]]]])
    precondition(student.actor?.admin == false && student.actor?.verified == false)
    let sample = #"行内 $x^2$ 和 \(a+b\) 以及 $$\frac{1}{2}$$ 和 \[y\]"#
    let formulas = FormulaPart.split(sample).compactMap { part -> String? in
      guard case let .math(tex, _, display) = part else { return nil }
      return (display ? "block " : "inline ") + tex
    }
    precondition(formulas == ["inline x^2", "inline a+b", #"block \frac{1}{2}"#, "block y"])
    for text in [#"`$x$`"#, #"```$code$```"#, #"\$10 和 \$20"#, "~~~$x$~~~"] {
      precondition(FormulaPart.split(text) == [.prose(text)])
    }
    precondition(FormulaPart.split(#"\[\frac{1}"#) == [.literal(#"\[\frac{1}"#)])
    precondition(FormulaPart.split("$x") == [.literal("$x")])
    let service = Client(transport: Fixture.self)
    let dialog = try await Document(service.fetch("api/dialog-messages", ["filter[dialog]": "8"]))
    var timeline = DialogTimeline()
    timeline.merge(dialog, older: false)
    precondition(timeline.rows.map(\.id) == ["1", "2", "3"])
    precondition(timeline.rows[0].sender?.name == "小茶" && !timeline.rows[0].canDelete)
    precondition(timeline.rows[1].senderID == "42" && timeline.rows[1].canDelete)
    timeline.merge(dialog, older: true)
    precondition(timeline.rows.count == 3)
    timeline.remove("2")
    precondition(timeline.rows.map(\.id) == ["1", "3"])
    func window(_ ids: [Int], next: Int?) -> Document {
      let rows: [JSON] = ids.map { ["id": String($0), "attributes": ["number": $0]] }
      return Document(["data": rows, "links": ["next": next.map { "?page%5Boffset%5D=\($0)" } ?? ""]])
    }
    timeline.merge(window([6,5], next: 2), older: false)
    timeline.merge(window([4,3], next: 4), older: true)
    timeline.merge(window([7,6], next: 2), older: false)
    precondition(timeline.rows.map(\.number) == [3,4,5,6,7] && timeline.next?["page[offset]"] == "5")
    timeline.merge(window([2,1], next: nil), older: true)
    precondition(timeline.rows.map(\.number) == Array(1...7) && timeline.next == nil)
    print("PASS formula delimiters, code, streaming, member roles and private chats")
    func route(_ path: String) -> NativeRoute {
      NativeRoute(URL(string: path, relativeTo: Client.forum)!.absoluteURL)
    }
    precondition(route("/polls/all") == .polls(nil))
    precondition(route("/polls/view/7") == .polls("7"))
    precondition(route("/polls/composer") == .pollComposer)
    precondition(route("/polls/view/0") == .unsupported)
    precondition(route("/polls/view/7%2F8") == .unsupported)
    precondition(route("/badges/early-bird") == .badge("early-bird"))
    precondition(route("/d/7-tea/3") == .topic("7-tea", 3))
    precondition(route("/following") == .following)
    let paged = Document(["links": ["next": "/api/polls?page%5Boffset%5D=20&include=options"]])
    precondition(paged.nextPage == ["page[offset]": "20"])
    print("PASS in-app routes and pagination")
    let me = try await service.login("sample", "fixture")
    precondition(me.verified && me.id == "42" && me.name == "测试")
    let boards = try await service.boards()
    precondition(boards.first?.canPost == true)
    let article = Client.payload(text: "正文", topic: nil, title: "示例帖子", boardID: "8")
    precondition(article.obj("data").relation("tags").list("data").first?.string("id") == "8")
    _ = try await service.fetch("api/discussions", body: article)
    let doc = Document([
      "data": [
        [
          "id": "7", "attributes": ["title": "例子"],
          "relationships": ["user": ["data": ["type": "users", "id": "-4"]]],
        ]
      ], "included": [["type": "users", "id": "-4", "attributes": ["displayName": "匿名楼主"]]],
    ])
    let sessionID = UUID()
    func key(_ session: UUID, search: String = "", following: Bool = false, revision: Int = 0) -> FeedKey {
      FeedKey(session: session, revision: revision, board: "", search: search, sort: "", following: following)
    }
    var cache = FeedCache()
    var feedPage = FeedPage()
    let now = Date()
    feedPage.apply(doc, reset: true, now: now)
    feedPage.apply(doc, reset: false, now: now.addingTimeInterval(110))
    cache[key(sessionID)] = feedPage
    precondition(cache[key(sessionID)]?.topics.count == 1 && feedPage.offset == 2)
    precondition(feedPage.isFresh(at: now.addingTimeInterval(119)) && !feedPage.isFresh(at: now.addingTimeInterval(120)))
    precondition(cache[key(UUID())] == nil && cache[key(sessionID, search: "搜索")] == nil)
    precondition(cache[key(sessionID, following: true)] == nil && cache[key(sessionID, revision: 1)] == nil)
    print("PASS feed cache freshness, pagination, deduplication and session/filter isolation")
    let topic = doc.topics[0]
    precondition(topic.author?.name == "匿名楼主")
    let reply = Client.payload(text: "回复", topic: topic, title: "", boardID: "")
    precondition(reply.obj("data").relation("discussion").obj("data").string("id") == "7")
    _ = try await service.fetch("api/posts", body: reply)
    let p = Post(
      [
        "attributes": [
          "contentHtml":
            #"<p>茶&amp;水<br>&#x1F375;</p><img src="https://example.org/a.png"><a href="javascript:void(0)"></a>"#
        ]
      ], author: nil)
    precondition(p.body == "茶&水\n🍵" && p.images.count == 1 && p.links.isEmpty)
    let req = try Client.request("api/discussions", query: ["filter[q]": "C++ & 茶馆"])
    precondition(req.url!.absoluteString.contains("%2B%2B"))
    print("PASS forum profile, board, anonymous, topic, reply, HTML, search")
    precondition(Client.isSite(Client.ai) && Client.isSite(Client.forum))
    precondition(!Client.isSite(URL(string: "https://example.org")!))
    let registered = try await service.register("sample", "sample@example.org", "fixture")
    precondition(registered.id == me.id)
    _ = try await service.fetch("api/forgot", body: ["email": "sample@example.org"])
    var poll = PollDraft()
    poll.question = "喝什么茶？"
    poll.options = ["绿茶", "红茶"]
    precondition(poll.valid)
    let discussion = Client.payload(
      text: "茶", topic: nil, title: "来投票", boardID: "8", tags: ["9"], poll: poll
    ).obj("data")
    precondition(
      discussion.attrs.obj("poll").list("options").count == 2
        && discussion.relation("tags").list("data").count == 2)
    poll.options = ["绿茶", " 绿茶 "]
    precondition(!poll.valid)
    let feed = try await service.topics(
      board: nil, search: "", offset: 0, sort: "-createdAt", following: true)
    precondition(feed.topics.first?.controls.allowed.contains("canRename") == true)
    let page = try await service.posts("7", offset: 0)
    precondition(page.posts.first?.polls.first?.options.count == 2)
    try await service.patch("posts", "12", ["isLiked": true])
    let liked = try await service.fetch("api/posts/12").obj("data")
    precondition(Post(liked, author: nil).likedBy.contains(me.id))
    try await service.patch("discussions", "7", ["subscription": NSNull()])
    _ = try await service.fetch("api/posts/13", method: "DELETE")
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".txt")
    try Data("abc".utf8).write(to: path)
    defer { try? FileManager.default.removeItem(at: path) }
    let file = try await DraftFile.read(path)
    let result = try await service.upload(path)
    precondition(result.list("data")[0].attrs.string("bbcode").contains("sample.txt"))
    _ = try await service.upload(file, shared: true, hidden: true)
    let snapshot = try await service.administration()
    precondition(snapshot.settings.string("forum_title") == "离线茶馆")
    precondition(snapshot.grants["viewForum"] == ["2", "3"])
    precondition(snapshot.enabled == ["fof-upload", "fof-seo", "fof-badges"])
    do {
      _ = try AdminSnapshot(document: Data("<main>Sign in</main>".utf8))
      preconditionFailure("Invalid admin response accepted")
    } catch is TeaError {}
    let seo = try await service.fetch("api/seo_meta/discussions-7").obj("data")
    precondition(seo.attrs.flag("autoUpdateData"))
    _ = try await service.fetch("api/seo_meta/" + seo.string("id"), body: ["data": ["attributes": ["title": "新标题"]]], method: "PATCH")
    let bisect = try await service.fetch("api/extension-bisect", body: ["issue": true, "end": false])
    precondition(bisect.string("stepsLeft") == "2")
    let badge = try await service.fetch("api/user-badges/7/toggle", body: ["action": "toggleFavorite"])
    precondition(badge.flag("is_primary"))
    let attrs: JSON = ["websocket.key": "fixture_key", "websocket.host": Client.forum.host!, "websocket.port": "443", "websocket.secure": true]
    precondition(RealtimeProtocol.url(attrs)?.absoluteString.hasPrefix("wss://forum.wflswiki.com/app/fixture_key?") == true)
    precondition(RealtimeProtocol.url(attrs.merging(["websocket.host": "example.org"]) { _, b in b }) == nil)
    let socket = RealtimeProtocol.frame(#"{"event":"pusher:connection_established","data":"{\"socket_id\":\"1.2\"}"}"#)
    precondition(socket?.data.string("socket_id") == "1.2")
    print("PASS admin snapshot, SEO, badges, extension bisect and WebSocket framing")
    let attachment = try await service.uploadAI(file)
    let bytes = try await service.download(attachment)
    precondition(bytes == file.data)
    print(
      "PASS register, forgot, forum permissions, polls, likes, mutation methods, multipart and AI files"
    )
    let chat = Chat()
    await chat.connect(service)
    precondition(chat.ready && chat.list.count == 1)
    await chat.open(chat.list[0], service)
    chat.draft = "继续讨论"
    chat.send(service)
    chat.send(service)
    for _ in 0..<100 where chat.sending { try await Task.sleep(for: .milliseconds(10)) }
    precondition(
      !chat.sending && chat.messages.count == 4 && chat.messages.last?.text == "茶馆"
        && chat.problem.isEmpty)
    chat.reset()
    precondition(chat.messages.isEmpty && chat.title == "说书人")
    print("PASS chat continuation, submit guard and reset")
    chat.draft = "上一个问题"
    chat.send(service)
    chat.draft = "刚输入的下一条"
    chat.stop()
    for _ in 0..<100 where chat.sending { try await Task.sleep(for: .milliseconds(10)) }
    precondition(!chat.sending && chat.stopped && chat.draft == "上一个问题\n刚输入的下一条")
    precondition(chat.messages.isEmpty && chat.problem == "已停止生成")
    print("PASS cancel generation preserves both drafts")
    let ai = try await service.connect()
    precondition(ai.flag("logged_in"))
    let history = try await service.history()
    let rows = try await service.messages(history[0].id)
    precondition(rows.count == 2 && rows[0].mine && rows[1].refs.count == 1)
    var last = Turn()
    try await service.stream("你好", 6) { last = $0 }
    precondition(
      last.complete && last.id == 6 && last.message.text == "茶馆" && last.remaining == 98
        && last.message.refs.count == 1)
    do {
      try last.receive(#"data: {"type":"error","error":"配额用尽"}"#)
      fatalError()
    } catch { precondition(error.localizedDescription == "配额用尽") }
    do {
      _ = try await service.fetch("missing")
      fatalError()
    } catch { precondition(error.localizedDescription == "禁止访问") }
    let manager = Chat()
    await manager.connect(service)
    precondition(manager.examples.first == "今天读什么？")
    await manager.open(history[0], service)
    try await manager.rename(history[0], "新标题", service)
    precondition(manager.title == "新标题" && manager.list.first?.title == manager.title)
    manager.draft = "保留"
    try await manager.delete(history[0], service)
    precondition(manager.list.isEmpty && manager.messages.isEmpty && manager.draft == "保留")
    manager.draft = ""
    manager.files = [file]
    manager.send(service)
    for _ in 0..<100 where manager.sending { try await Task.sleep(for: .milliseconds(10)) }
    precondition(manager.messages.first?.attachments.first?.id == 3 && manager.files.isEmpty)
    try await manager.delete(nil, service)
    precondition(manager.list.isEmpty)
    print("PASS conversation rename, delete, clear, draft retention and file-only message")
    print("PASS AI history, SSE, discard, references, quota and failures")
  }
}
