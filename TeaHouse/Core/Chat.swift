import Combine
import Foundation

@MainActor final class Chat: ObservableObject {
  @Published var ready = false
  @Published var busy = false
  @Published var sending = false
  @Published var problem = ""
  @Published var title = "说书人"
  @Published var quota = ""
  @Published var list = [Conversation]()
  @Published var messages = [Message]()
  @Published var draft = ""
  @Published var stopped = false
  @Published var files = [DraftFile]()
  @Published var examples = ["怎么在茶馆发第一篇帖子？", "帮我整理一份词条大纲", "如何理解向心加速度？"]
  private(set) var id: Int?
  var hasDraft: Bool { !draft.clean.isEmpty || !files.isEmpty }
  func rename(_ row: Conversation, _ value: String, _ client: Client) async throws {
    let name = value.clean
    guard (1...100).contains(name.unicodeScalars.count) else { throw TeaError("标题需 1 至 100 字") }
    let result = try await client.fetch(
      "api/conversations/" + String(row.id), body: ["title": name], ai: true, method: "PATCH")
    guard result.obj("conversation")["id"] as? Int == row.id else {
      throw TeaError("请重新加载历史记录确认标题")
    }
    if let i = list.firstIndex(where: { $0.id == row.id }) {
      list[i] = Conversation(id: row.id, title: name)
    }
    if id == row.id { title = name }
  }
  func delete(_ row: Conversation?, _ client: Client) async throws {
    guard !busy && !sending else { throw TeaError("请等待对话完成") }
    let path = "api/conversations" + (row.map { "/" + String($0.id) } ?? "")
    let result = try await client.fetch(path, ai: true, method: "DELETE")
    guard result.flag("ok") else { throw TeaError("未能确认删除结果") }
    if row == nil || row?.id == id {
      id = nil
      messages = []
      title = "说书人"
      problem = ""
    }
    list.removeAll { row == nil || row?.id == $0.id }
  }
  private var running: Task<Void, Never>?
  func connect(_ client: Client) async {
    guard !busy && !sending else { return }
    busy = true
    stopped = false
    problem = ""
    defer { busy = false }
    do {
      let me = try await client.connect()
      let q = me.obj("quota")
      quota = q.flag("unlimited") ? "不限额" : "今日剩余 \(q.string("remaining")) tokens"
      list = try await client.history()
      ready = true
      if let values = try? await client.fetch("api/examples", ai: true).list("examples").map({
        $0.string("text").clean
      }).filter({ !$0.isEmpty }), Set(values).count == 3 && values.count == 3 {
        examples = values
      }
    } catch { if !Task.isCancelled { problem = error.localizedDescription } }
  }
  func open(_ row: Conversation, _ client: Client) async {
    guard !sending && !busy else { return }
    busy = true
    stopped = false
    problem = ""
    defer { busy = false }
    do {
      messages = try await client.messages(row.id)
      id = row.id
      title = row.title
      files = []
      draft = ""
    } catch { problem = error.localizedDescription }
  }
  func reset() {
    files = []
    id = nil
    messages = []
    title = "说书人"
    draft = ""
    problem = ""
  }
  func stop() { running?.cancel() }
  func send(_ client: Client) {
    let question = draft.clean
    guard ready && hasDraft && !sending && !busy else { return }
    guard question.unicodeScalars.count <= 6000 else {
      problem = "每条消息最多 6000 字"
      return
    }
    let selected = files
    files = []
    draft = ""
    stopped = false
    problem = ""
    sending = true
    messages.append(Message(mine: true, text: question))
    messages.append(Message(mine: false, text: ""))
    running = Task {
      defer {
        sending = false
        running = nil
      }
      do {
        var uploaded = [Attachment]()
        do {
          for item in selected {
            try Task.checkCancellation()
            uploaded.append(try await client.uploadAI(item))
          }
        } catch {
          let abandoned = uploaded
          Task {
            for file in abandoned {
              _ = try? await client.fetch(
                "api/attachments/" + String(file.id), ai: true, method: "DELETE")
            }
          }
          throw error
        }
        try Task.checkCancellation()
        messages[messages.count - 2].attachments = uploaded
        try await client.stream(question, id, attachments: uploaded) { turn in
          if let newID = turn.id { self.id = newID }
          if let title = turn.title { self.title = title }
          self.messages[self.messages.count - 1] = turn.message
          if let left = turn.remaining { self.quota = "今日剩余 \(left) tokens" }
        }
      } catch {
        if messages.last?.text.isEmpty == true {
          messages.removeLast(2)
          files = selected
          if !question.isEmpty { draft = draft.isEmpty ? question : question + "\n" + draft }
        }
        stopped = Task.isCancelled
        problem = stopped ? "已停止生成" : error.localizedDescription
      }
      if let id {
        list.removeAll { $0.id == id }
        list.insert(Conversation(id: id, title: title), at: 0)
      }
    }
  }
}
