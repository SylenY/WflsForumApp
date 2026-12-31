import Foundation
import Security

private enum Remember {
  static let key: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "com.wflswiki.teahouse", kSecAttrAccount as String: "forum-session",
  ]
  static func restore(into jar: HTTPCookieStorage) {
    var query = key
    query[kSecReturnData as String] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
      let bytes = result as? Data,
      let values = try? JSONDecoder().decode([String: String].self, from: bytes),
      let name = values["name"], let value = values["value"], let end = Double(values["end"] ?? ""),
      end > Date().timeIntervalSince1970,
      let cookie = HTTPCookie(properties: [
        .domain: Client.forum.host()!, .path: "/", .secure: "TRUE", .name: name, .value: value,
        .expires: Date(timeIntervalSince1970: end),
      ])
    else { return }
    jar.setCookie(cookie)
  }
  static func clear() { SecItemDelete(key as CFDictionary) }
  static func save(_ jar: HTTPCookieStorage) {
    guard let c = jar.cookies(for: Client.forum)?.first(where: { $0.name.hasSuffix("remember") }),
      let end = c.expiresDate,
      let data = try? JSONEncoder().encode([
        "name": c.name, "value": c.value, "end": String(end.timeIntervalSince1970),
      ])
    else { return }
    clear()
    var query = key
    query[kSecValueData as String] = data
    query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    SecItemAdd(query as CFDictionary, nil)
  }
}
private final class Redirects: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    guard let u = request.url, u.scheme == "https", u.port == nil,
      [Client.forum.host(), Client.ai.host()].contains(u.host()), request.httpMethod == "GET"
    else { return completionHandler(nil) }
    completionHandler(request)
  }
}
private final class UploadRedirects: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
}
final class Client {
  static let forum = URL(string: "https://forum.wflswiki.com")!
  static let ai = URL(string: "https://ai.wflswiki.com")!
  private let session: URLSession
  private let canPersist: Bool
  private let jar: HTTPCookieStorage
  init(restore: Bool = true, transport: URLProtocol.Type? = nil) {
    let config = URLSessionConfiguration.ephemeral
    if let transport { config.protocolClasses = [transport] }
    config.timeoutIntervalForRequest = 65
    config.urlCache = nil
    config.httpCookieAcceptPolicy = .always
    config.urlCredentialStorage = nil
    jar = config.httpCookieStorage!
    canPersist = transport == nil
    if restore && canPersist { Remember.restore(into: jar) }
    session = URLSession(configuration: config, delegate: Redirects(), delegateQueue: nil)
  }
  deinit { session.invalidateAndCancel() }
  static func request(
    _ path: String, query: [String: String] = [:], body: JSON? = nil, ai: Bool = false
  ) throws -> URLRequest {
    let host = ai ? Self.ai : Self.forum
    var parts = URLComponents(
      url: host.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
    if !query.isEmpty {
      parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
      parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(
        of: "+", with: "%2B")
    }
    guard let url = parts.url else { throw TeaError("链接无效") }
    var request = URLRequest(url: url)
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if ai { request.setValue("1", forHTTPHeaderField: "X-Wiki-AI") }
    if let body {
      request.httpMethod = "POST"
      request.httpBody = try JSONSerialization.data(withJSONObject: body)
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.setValue(host.absoluteString, forHTTPHeaderField: "Origin")
    }
    return request
  }
  static func check(_ response: URLResponse, _ data: Data) throws {
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard !(200...299).contains(status) else { return }
    let obj = (try? JSONSerialization.jsonObject(with: data)) as? JSON ?? [:]
    let detail = obj.list("errors").first?.string("detail") ?? obj.string("error")
    if !detail.isEmpty && detail.count < 240 { throw TeaError(detail) }
    throw TeaError(
      [
        401: "请重新登录茶馆", 403: "当前账号无权进行此操作", 404: "内容不存在或已被移除", 419: "登录状态过期，请重试", 422: "请核对提交的内容",
        429: "操作频繁，请稍后重试",
      ][status] ?? "服务暂不可用（\(status)）")
  }
  private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
    let (data, response) = try await session.data(for: request)
    try Task.checkCancellation()
    try Self.check(response, data)
    return (data, response)
  }
  func administration() async throws -> AdminSnapshot {
    var request = try Self.request("admin")
    request.setValue("text/html", forHTTPHeaderField: "Accept")
    let (bytes, response) = try await send(request)
    guard let url = response.url, Self.isSite(url), url.host == Self.forum.host,
      url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "admin"
    else { throw TeaError("请使用管理员账号登录茶馆") }
    return try AdminSnapshot(document: bytes)
  }
  func sitemap() async throws -> String {
    let (bytes, _) = try await send(Self.request("sitemap.xml"))
    let text = String(decoding: bytes, as: UTF8.self)
    guard text.contains("<urlset") || text.contains("<sitemapindex") else { throw TeaError("站点未返回有效的 XML 站点地图") }
    let count = text.components(separatedBy: "<loc>").count - 1
    return text.contains("<sitemapindex") ? "站点地图索引包含 \(count) 项。" : "站点地图包含 \(count) 个网址。"
  }
  func fetchRows(_ path: String, _ query: [String: String] = [:]) async throws -> [JSON] {
    let (bytes, _) = try await send(Self.request(path, query: query))
    guard let rows = try? JSONSerialization.jsonObject(with: bytes) as? [JSON] else {
      throw TeaError("服务返回了无法识别的列表")
    }
    return rows
  }
  func fetch(
    _ path: String, _ query: [String: String] = [:], body: JSON? = nil, ai: Bool = false,
    method: String? = nil
  )
    async throws -> JSON
  {
    var request = try Self.request(path, query: query, body: body, ai: ai)
    if let method { request.httpMethod = method }
    return try await perform(request, ai: ai)
  }
  private func perform(_ input: URLRequest, ai: Bool = false) async throws -> JSON {
    var request = input
    if request.httpMethod != "GET" {
      request.setValue((ai ? Self.ai : Self.forum).absoluteString, forHTTPHeaderField: "Origin")
    }
    if request.httpMethod != "GET" && !ai {
      let (_, r) = try await send(Self.request("api", query: ["include": "actor"]))
      guard let csrf = (r as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-CSRF-Token") else {
        throw TeaError("无法获取茶馆会话，请稍后重试")
      }
      request.setValue(csrf, forHTTPHeaderField: "X-CSRF-Token")
    }
    let (bytes, response) = try await send(request)
    if bytes.isEmpty
      && (request.httpMethod != "GET" || (response as? HTTPURLResponse)?.statusCode == 204)
    {
      return [:]
    }
    guard let json = try? JSONSerialization.jsonObject(with: bytes) as? JSON else {
      throw TeaError("服务返回了无法识别的内容")
    }
    return json
  }
  @discardableResult func patch(
    _ type: String, _ id: String, _ attributes: JSON, relationships: JSON = [:]
  ) async throws -> JSON {
    var row: JSON = ["type": type, "id": id, "attributes": attributes]
    if !relationships.isEmpty { row["relationships"] = relationships }
    return try await fetch("api/\(type)/\(id)", body: ["data": row], method: "PATCH")
  }
  func register(_ username: String, _ email: String, _ password: String) async throws -> Member {
    _ = try await fetch(
      "register", body: ["username": username, "email": email, "password": password])
    guard let profile = try await actor() else { throw TeaError("已提交注册，请返回登录并检查邮箱") }
    if canPersist { Remember.save(jar) }
    return profile
  }
  static func readFile(_ url: URL, limit: Int) throws -> Data {
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    guard let data = try file.read(upToCount: limit + 1), !data.isEmpty else {
      throw TeaError("文件不能为空")
    }
    guard data.count <= limit else { throw TeaError("文件不能超过 \(limit/1_048_576) MB") }
    return data
  }
  func upload(_ url: URL, avatarFor user: String? = nil, shared: Bool = false, hidden: Bool = false) async throws -> JSON {
    let data = try Self.readFile(url, limit: 32 * 1_048_576)
    return try await upload(DraftFile(filename: url.lastPathComponent, data: data), avatarFor: user, shared: shared, hidden: hidden)
  }
  func upload(_ file: DraftFile, avatarFor user: String? = nil, shared: Bool = false, hidden: Bool = false) async throws -> JSON {
    var fields: [String: String] = [:]
    if user == nil && shared { fields["options[shared]"] = "true" }
    if user == nil && hidden { fields["options[hidden]"] = "true" }
    return try await multipart(file, path: user.map { "api/users/\($0)/avatar" } ?? "api/fof/upload",
                               field: user == nil ? "files[]" : "avatar", fields: fields)
  }
  func multipart(_ file: DraftFile, path: String, field key: String, mime: String = "application/octet-stream", fields: [String: String] = [:]) async throws -> JSON {
    let data = file.data
    let boundary = UUID().uuidString
    let name = file.filename.regex(#"[\x00-\x1f"\\]"#, "_")
    var req = try Self.request(path)
    req.httpMethod = "POST"
    req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    let options = fields.sorted(by: { $0.key < $1.key }).map { key, value in
      "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n"
    }.joined()
    var body = Data(
      (options + "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"; filename=\"\(name)\"\r\nContent-Type: \(mime)\r\n\r\n").utf8)
    body.append(data)
    body.append(Data("\r\n--\(boundary)--\r\n".utf8))
    req.httpBody = body
    return try await perform(req)
  }
  func actor() async throws -> Member? {
    try await Document(fetch("api", ["include": "actor"])).actor
  }
  func login(_ name: String, _ password: String) async throws -> Member {
    do {
      _ = try await fetch(
        "login", body: ["identification": name, "password": password, "remember": true])
    } catch let e as TeaError where e.message == "请重新登录茶馆" { throw TeaError("账号或密码不正确") }
    guard let member = try await actor() else { throw TeaError("登录未完成，请重试") }
    if canPersist { Remember.save(jar) }
    return member
  }
  // Only the two first-party origins are mapped to native destinations.
  static func isSite(_ url: URL) -> Bool {
    url.scheme == "https" && url.user == nil && url.password == nil && url.port == nil
      && [forum.host, ai.host].contains(url.host)
  }
  func forget() { if canPersist { Remember.clear() } }
  func logout() async {
    defer { session.invalidateAndCancel() }
    if jar.cookies(for: Self.ai)?.contains(where: { $0.name == "wiki_ai_session" }) == true {
      _ = try? await fetch("auth/logout", body: [:], ai: true)
    }
    _ = try? await fetch("logout", body: [:])
  }
  func boards() async throws -> [Board] { try await fetch("api/tags").list("data").map(Board.init) }
  func topics(
    board: Board?, search: String, offset: Int, sort: String = "", following: Bool = false
  ) async throws -> Document {
    var query = [
      "include": "user,tags,firstPost", "page[limit]": "20", "page[offset]": String(offset),
    ]
    if !sort.isEmpty { query["sort"] = sort }
    if following { query["filter[subscription]"] = "following" }
    if !search.clean.isEmpty { query["filter[q]"] = search.clean }
    if let board { query["filter[tag]"] = board.slug }
    return try await Document(fetch("api/discussions", query))
  }
  func posts(_ id: String, offset: Int, near: Int? = nil) async throws -> Document {
    var query = [
      "filter[discussion]": id, "include": "user,likes,polls.options,polls.myVotes",
      "sort": "number", "page[limit]": "30", "page[offset]": String(offset),
    ]
    if let near { query["page[near]"] = String(near) }
    return try await Document(fetch("api/posts", query))
  }
  static func payload(
    text: String, topic: Topic?, title: String, boardID: String, tags: Set<String> = [],
    poll: PollDraft? = nil
  ) -> JSON {
    if let topic {
      return [
        "data": [
          "type": "posts", "attributes": ["content": text],
          "relationships": ["discussion": ["data": ["type": "discussions", "id": topic.id]]],
        ]
      ]
    }
    var attributes: JSON = ["title": title, "content": text]
    if let poll { attributes["poll"] = poll.attrs }
    let selected = ([boardID] + tags.sorted()).map { ["type": "tags", "id": $0] }
    return [
      "data": [
        "type": "discussions", "attributes": attributes,
        "relationships": ["tags": ["data": selected]],
      ]
    ]
  }
  func connect() async throws -> JSON {
    let me = try await fetch("api/me", ai: true)
    if me.flag("logged_in") { return me }
    _ = try await send(Self.request("login/start", ai: true))
    let profile = try await fetch("api/me", ai: true)
    guard profile.flag("logged_in") else { throw TeaError("说书人登录失败，请检查茶馆登录及学生认证状态") }
    return profile
  }
  func history() async throws -> [Conversation] {
    let list = try await fetch("api/conversations", ai: true).list("conversations")
    return try JSONDecoder().decode(
      [Conversation].self, from: JSONSerialization.data(withJSONObject: list))
  }
  func messages(_ id: Int) async throws -> [Message] {
    try await fetch("api/conversations/\(id)", ai: true).list("messages").map { row in
      let refs = row.obj("sources").list("sources")
      return Message(
        mine: row.string("role") == "user", text: row.string("content"),
        refs: (try? JSONDecoder().decode(
          [Reference].self, from: JSONSerialization.data(withJSONObject: refs))) ?? [],
        attachments: (try? JSONDecoder().decode(
          [Attachment].self,
          from: JSONSerialization.data(withJSONObject: row.obj("sources").list("attachments"))))
          ?? [])
    }
  }
  func uploadAI(_ file: DraftFile) async throws -> Attachment {
    let result = try await fetch(
      "api/upload",
      body: ["filename": file.filename, "data_base64": file.data.base64EncodedString()], ai: true)
    return try JSONDecoder().decode(
      Attachment.self, from: JSONSerialization.data(withJSONObject: result.obj("attachment")))
  }
  static func textbookUploadRequest(_ ticket: JSON, boundary: String) throws -> URLRequest {
    let token = ticket.string("token")
    guard (1...4096).contains(token.utf8.count),
      token.range(of: #"^[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil,
      let url = URL(string: ticket.string("upload_url")),
      url.absoluteString == "https://cdn.wflswiki.com:20081/api/textbook-upload"
    else { throw TeaError("上传凭证无效，请重试") }
    var request = URLRequest(url: url, timeoutInterval: 180)
    request.httpMethod = "POST"
    request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    request.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    return request
  }

  func uploadTextbook(_ source: URL, subject: String, volume: String) async throws {
    let accessed = source.startAccessingSecurityScopedResource()
    defer { if accessed { source.stopAccessingSecurityScopedResource() } }
    let boundary = "TeaHouse-" + UUID().uuidString
    let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(boundary)
    defer { try? FileManager.default.removeItem(at: temporary) }
    try await Self.stageTextbook(source, at: temporary, boundary: boundary, subject: subject, volume: volume)
    let ticket = try await fetch("api/upload-token", body: ["purpose": "textbook"], ai: true)
    let request = try Self.textbookUploadRequest(ticket, boundary: boundary)
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    let upload = URLSession(configuration: config, delegate: UploadRedirects(), delegateQueue: nil)
    defer { upload.finishTasksAndInvalidate() }
    let (bytes, response) = try await upload.upload(for: request, fromFile: temporary)
    try Self.check(response, bytes)
    guard let result = try JSONSerialization.jsonObject(with: bytes) as? JSON,
      !result.obj("textbook").isEmpty
    else { throw TeaError("上传返回的教材信息无效") }
  }

  static func stageTextbook(_ source: URL, at destination: URL, boundary: String, subject: String, volume: String) async throws {
    let limit = 200 * 1024 * 1024
    let info = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard info.isRegularFile == true, source.pathExtension.lowercased() == "pdf" else {
      throw TeaError("请选择 PDF 文件")
    }
    guard (1...limit).contains(info.fileSize ?? 0) else { throw TeaError("PDF 必须小于或等于 200 MB，且不能为空") }
    let input = try FileHandle(forReadingFrom: source)
    defer { try? input.close() }
    let first = try input.read(upToCount: 1024 * 1024) ?? Data()
    guard first.starts(with: Data("%PDF-".utf8)) else { throw TeaError("这个文件不是有效的 PDF") }
    guard FileManager.default.createFile(atPath: destination.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
      throw TeaError("无法准备上传文件，请检查设备存储空间")
    }
    let output = try FileHandle(forWritingTo: destination)
    defer { try? output.close() }
    func write(_ value: String) throws { try output.write(contentsOf: Data(value.utf8)) }
    for (name, value) in [("subject", subject), ("volume", volume)] {
      try write("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
    }
    let filename = source.lastPathComponent.map { $0.isNewline || $0 == "\"" || $0 == "\\" ? "_" : $0 }
    try write("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(String(filename))\"\r\nContent-Type: application/pdf\r\n\r\n")
    try output.write(contentsOf: first)
    var size = first.count
    while let chunk = try input.read(upToCount: 1024 * 1024), !chunk.isEmpty {
      try Task.checkCancellation()
      size += chunk.count
      guard size <= limit else { throw TeaError("PDF 不能超过 200 MB") }
      try output.write(contentsOf: chunk)
    }
    try write("\r\n--\(boundary)--\r\n")
  }
  func download(_ file: Attachment) async throws -> Data {
    let (data, _) = try await send(Self.request("api/attachments/\(file.id)", ai: true))
    guard data.count == file.size else { throw TeaError("附件下载不完整，请重试") }
    return data
  }
  func stream(
    _ text: String, _ id: Int?, attachments: [Attachment] = [], update: @MainActor (Turn) -> Void
  ) async throws {
    var body: JSON = ["message": text]
    if !attachments.isEmpty { body["attachment_ids"] = attachments.map(\.id) }
    if let id { body["conversation_id"] = id }
    var req = try Self.request("api/chat", body: body, ai: true)
    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    let (bytes, response) = try await session.bytes(for: req)
    defer { bytes.task.cancel() }
    if response.mimeType != "text/event-stream" {
      var data = Data()
      for try await byte in bytes.prefix(8192) { data.append(byte) }
      try Self.check(response, data)
      throw TeaError("未收到说书人回复，请重新连接")
    }
    var turn = Turn()
    for try await line in bytes.lines {
      try Task.checkCancellation()
      guard line.hasPrefix("data:") else { continue }
      try turn.receive(line)
      await update(turn)
      if turn.complete { return }
    }
    throw TeaError("连接中断，请从历史记录检查回答")
  }
}

extension Client {
  func requestPasswordReset(_ email: String) async throws {
    _ = try await fetch("api/forgot", body: ["email": email])
  }

  func completeEmailAction(_ token: String, password: String?) async throws -> Member {
    guard (1...180).contains(token.utf8.count), token.utf8.allSatisfy({
      (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
    }) else { throw TeaError("邮件链接无效") }
    let (_, bootstrap) = try await send(Self.request("api"))
    guard let csrf = (bootstrap as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-CSRF-Token") else {
      throw TeaError("无法获取茶馆会话，请稍后重试")
    }
    var values = ["csrfToken": csrf]
    if let password {
      values["passwordToken"] = token
      values["password"] = password
      values["password_confirmation"] = password
    }
    var form = URLComponents()
    form.queryItems = values.map { URLQueryItem(name: $0.key, value: $0.value) }
    var request = try Self.request(password == nil ? "confirm/" + token : "reset")
    request.httpMethod = "POST"
    request.setValue(Self.forum.absoluteString, forHTTPHeaderField: "Origin")
    request.setValue(csrf, forHTTPHeaderField: "X-CSRF-Token")
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
    let (_, response) = try await send(request)
    guard let url = response.url, Self.isSite(url), url.host == Self.forum.host,
      ["", "/", "/all"].contains(url.path), let member = try await actor()
    else { throw TeaError("无法处理此链接。请确认链接尚未过期并检查密码要求。") }
    return member
  }
}

extension Client {
  func downloadForumFile(_ url: URL) async throws -> Data {
    guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil, url.host != nil else {
      throw TeaError("不支持此下载地址")
    }
    let downloader: URLSession
    let authenticated = Self.isSite(url)
    if authenticated {
      downloader = session
    } else {
      let config = URLSessionConfiguration.ephemeral
      config.httpShouldSetCookies = false
      config.httpCookieStorage = nil
      config.urlCredentialStorage = nil
      downloader = URLSession(configuration: config)
    }
    defer { if !authenticated { downloader.finishTasksAndInvalidate() } }
    let (local, response) = try await downloader.download(from: url)
    defer { try? FileManager.default.removeItem(at: local) }
    guard response.url?.scheme == "https" else { throw TeaError("下载连接不安全") }
    try Self.check(response, Data())
    return try Self.readFile(local, limit: 32 * 1_048_576)
  }
}
