import Charts
import SwiftUI
import UniformTypeIdentifiers

private func countText(_ row: JSON, _ key: String) -> String {
  (Int(row.string(key)) ?? 0).formatted()
}

private func timeText(_ row: JSON, _ key: String) -> String {
  let value = row.string(key)
  let date: Date?
  if let number = Double(value), number.isFinite, number > 0 {
    date = Date(timeIntervalSince1970: number > 1e12 ? number / 1000 : number)
  } else {
    date = ISO8601DateFormatter().date(from: value)
  }
  return date?.formatted(date: .numeric, time: .shortened) ?? "—"
}

struct StoryAdministration: View {
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var stats: JSON = [:]
  @State private var authorized = false

  var body: some View {
    List {
      if authorized {
        Section("管理") {
          NavigationLink("课本知识库") { StoryTextbooks() }
          NavigationLink("对话审核") { StoryAudit() }
        }
      }
      if !stats.isEmpty {
        ForEach(["today", "last_7_days", "last_30_days"], id: \.self) { key in
          let period = stats.obj("periods").obj(key)
          Section(key == "today" ? "今天" : (key == "last_7_days" ? "最近七天" : "最近三十天")) {
            LabeledContent("活跃用户", value: countText(period, "active_users"))
            LabeledContent("提问次数", value: countText(period, "questions"))
            LabeledContent("用量（令牌）", value: countText(period, "tokens"))
          }
        }
        Section("近三十天提问趋势") {
          let points = stats.list("trend").suffix(30)
          if points.contains(where: { (Int($0.string("questions")) ?? 0) > 0 }) {
            Chart(Array(points), id: \.selfDate) { point in
              BarMark(x: .value("日期", String(point.string("date").suffix(5))),
                      y: .value("提问次数", Int(point.string("questions")) ?? 0))
            }.chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) }.frame(minHeight: 150)
          } else { Text("近三十天暂无提问记录").foregroundStyle(.secondary) }
          LabeledContent("统计时区", value: stats.string("timezone"))
          LabeledContent("生成时间（本地）", value: timeText(stats, "generated_at"))
        }
        Section("今日活跃用户") {
          let users = stats.list("active_users_today")
          if users.isEmpty { Text("今天暂无活跃用户").foregroundStyle(.secondary) }
          ForEach(users.indices, id: \.self) { index in
            let row = users[index]
            VStack(alignment: .leading, spacing: 4) {
              Text(row.string("username") + (row.flag("is_admin") ? " · 管理员" : "")).font(.headline)
              Text("提问 \(countText(row, "questions")) · 令牌 \(countText(row, "tokens"))")
              Text("最后活跃 \(timeText(row, "last_active_at"))").font(.caption).foregroundStyle(.secondary)
            }
          }
        }
      }
      Button("刷新统计") { operation.run { try await load() } }
    }.navigationTitle("说书人管理").working(operation)
      .onAppear { if stats.isEmpty { operation.run { try await load() } } }
  }

  private func load() async throws {
    authorized = try await account.client.connect().flag("is_admin")
    guard authorized else { stats = [:]; throw TeaError("当前账号没有说书人管理权限") }
    stats = try await account.client.fetch("api/admin/stats", ai: true)
  }
}

private extension Dictionary where Key == String, Value == Any {
  var selfDate: String { string("date") }
}

private struct StoryTextbooks: View {
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var textbooks: [JSON] = []
  @State private var subject = ""
  @State private var volume = ""
  @State private var file: URL?
  @State private var picking = false
  @State private var pending: Action?
  @State private var note = ""
  @State private var reading = false

  private struct Action {
    let id: String
    let delete: Bool
    let title: String
  }

  var body: some View {
    Form {
      Section("上传课本") {
        TextField("科目", text: $subject)
        TextField("册次", text: $volume)
        Button { picking = true } label: { Label(file?.lastPathComponent ?? "选择 PDF", systemImage: "doc") }
        Button("上传课本") {
          guard let file else { return }
          operation.run {
            note = ""
            try await account.client.uploadTextbook(file, subject: subject.clean, volume: volume.clean)
            self.file = nil; subject = ""; volume = ""
            note = "上传完成，课本进入处理队列。"
            try await load()
          }
        }.disabled(file == nil || subject.clean.isEmpty || volume.clean.isEmpty)
        Text(note.isEmpty ? "支持最大 200 MB 的 PDF。" : note).font(.footnote).foregroundStyle(.secondary)
      }
      Section("课本列表") {
        if textbooks.isEmpty { Text("暂无课本").foregroundStyle(.secondary) }
        ForEach(textbooks, id: \.identifier) { row in
          let title = [row.string("subject"), row.string("volume")].joined(separator: " · ")
          VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(row.string("filename")).foregroundStyle(.secondary)
            if let size = Int64(row.string("size")) { Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)).font(.caption) }
            textbookStatus(row)
            HStack {
              Button("重建索引") { pending = Action(id: row.identifier, delete: false, title: title) }
                .disabled(isProcessing(row)).buttonStyle(.borderless)
              Spacer()
              Button("删除", role: .destructive) { pending = Action(id: row.identifier, delete: true, title: title) }
                .buttonStyle(.borderless)
            }.disabled(row.identifier.isEmpty)
          }
        }
        Button("刷新课本列表") { operation.run { try await load() } }
      }
    }.navigationTitle("课本知识库").inputForm().working(operation)
      .task {
        do { try await load() } catch is CancellationError {} catch { operation.error = error.localizedDescription }
        while !Task.isCancelled {
          do {
            try await Task.sleep(for: .seconds(3))
            if !operation.busy && textbooks.contains(where: isProcessing) { try await load() }
          } catch is CancellationError { break } catch { /* Keep the last snapshot until the next check. */ }
        }
      }
      .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf]) { result in
        switch result {
        case .success(let url): file = url
        case .failure(let error): operation.error = error.localizedDescription
        }
      }
      .confirmationDialog(pending?.delete == true ? "删除这本课本？" : "重新构建课本索引？",
        isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
        titleVisibility: .visible, presenting: pending) { action in
          Button(action.delete ? "删除课本" : "重建索引", role: action.delete ? .destructive : nil) {
            operation.run {
              let base = "api/admin/textbooks/" + action.id
              if action.delete { _ = try await account.client.fetch(base, ai: true, method: "DELETE") }
              else { _ = try await account.client.fetch(base + "/rebuild", body: [:], ai: true) }
              try await load(wait: true)
            }
          }
        } message: { action in Text(action.title + (action.delete ? "。删除后无法恢复。" : "")) }
  }

  private func isProcessing(_ row: JSON) -> Bool {
    ["queued", "processing", "summarizing"].contains(row.string("status"))
  }
  @ViewBuilder private func textbookStatus(_ row: JSON) -> some View {
    switch row.string("status") {
    case "queued": Label("排队中", systemImage: "clock")
    case "processing", "summarizing":
      let done = max(0, Int(row.string("pages_done")) ?? 0)
      let total = max(0, Int(row.string("pages_total")) ?? 0)
      let action = row.string("status") == "processing" ? "解析中" : "正在生成章节摘要"
      if total > 0 { ProgressView("\(action) · \(done)/\(total) 页", value: Double(min(done, total)), total: Double(total)) }
      else { Label(action, systemImage: "hourglass") }
    case "ready":
      Text("已就绪 · \(countText(row, "chunk_count")) 个片段 · 摘要已生成 \(countText(row, "summary_generated")) 章，缺失 \(countText(row, "summary_missing")) 章")
    case "error": Label(row.string("error").isEmpty ? "处理失败" : row.string("error"), systemImage: "exclamationmark.circle").foregroundStyle(.red)
    default: Text(row.string("status").isEmpty ? "状态未知" : row.string("status"))
    }
  }
  private func load(wait: Bool = false) async throws {
    while wait && reading { try await Task.sleep(for: .milliseconds(100)) }
    guard !reading else { return }
    reading = true
    defer { reading = false }
    textbooks = try await account.client.fetch("api/admin/textbooks", ai: true).list("textbooks")
  }
}

private struct StoryAudit: View {
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var query = ""
  @State private var user = ""
  @State private var date = Date()
  @State private var filterDate = false
  @State private var rows: [JSON] = []
  @State private var total = 0
  @State private var page = 0
  @State private var loaded = false
  @State private var activeFilters: [String: String] = [:]
  private let pageSize = 50

  var body: some View {
    Form {
      Section("查找对话") {
        TextField("标题或消息关键词", text: $query)
        TextField("用户名或用户编号", text: $user)
        Toggle("按日期筛选", isOn: $filterDate)
        if filterDate { DatePicker("日期", selection: $date, displayedComponents: .date) }
        HStack {
          Button("查询") { search() }.buttonStyle(.borderless)
          Spacer()
          Button("清除筛选") { query = ""; user = ""; filterDate = false; search() }.buttonStyle(.borderless)
        }
      }
      Section("查询结果") {
        if rows.isEmpty && loaded { Text("没有符合条件的对话").foregroundStyle(.secondary) }
        ForEach(rows, id: \.identifier) { row in
          NavigationLink { StoryAuditDetail(id: row.identifier) } label: {
            VStack(alignment: .leading, spacing: 4) {
              Text(row.string("title").isEmpty ? "未命名对话" : row.string("title")).font(.headline)
              Text(row.string("username"))
              Text(row.string("preview")).lineLimit(2)
              Text("提问 \(countText(row, "question_count")) · 附件 \(countText(row, "attachment_count")) · \(timeText(row, "updated_at")) \(row.string("app"))")
                .font(.caption).foregroundStyle(.secondary)
            }
          }
        }
        if loaded {
          Text("共 \(total.formatted()) 条 · 第 \(page + 1)/\(max(1, (total + pageSize - 1) / pageSize)) 页")
          HStack {
            Button("上一页") { changePage(page - 1) }.buttonStyle(.borderless).disabled(page == 0)
            Spacer()
            Button("下一页") { changePage(page + 1) }.buttonStyle(.borderless).disabled((page + 1) * pageSize >= total)
          }
        }
      }
    }.navigationTitle("对话审核").inputForm().working(operation)
      .onAppear { if !loaded { search() } }
  }
  private func changePage(_ page: Int) { operation.run { try await load(page, filters: activeFilters) } }
  private func search() {
    var filters = ["q": query.clean, "user": user.clean]
    if filterDate {
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.dateFormat = "yyyy-MM-dd"
      filters["date"] = formatter.string(from: date)
    }
    operation.run { try await load(0, filters: filters) }
  }
  private func load(_ requested: Int, filters: [String: String]) async throws {
    let params = filters.merging(["limit": String(pageSize), "offset": String(requested * pageSize)]) { _, b in b }
    let result = try await account.client.fetch("api/admin/conversations", params, ai: true)
    let total = max(0, Int(result.string("total")) ?? 0)
    let last = max(0, (total - 1) / pageSize)
    if requested > last { try await load(last, filters: filters); return }
    self.total = total; page = requested; rows = result.list("conversations"); activeFilters = filters; loaded = true
  }
}

private struct StoryAuditDetail: View {
  let id: String
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var result: JSON = [:]
  var body: some View {
    let conversation = result.obj("conversation")
    List {
      if !result.isEmpty {
        Section("对话信息") {
          LabeledContent("用户", value: conversation.string("username"))
          LabeledContent("用户编号", value: conversation.string("uid"))
          if !conversation.string("app").isEmpty { LabeledContent("来源应用", value: conversation.string("app")) }
          LabeledContent("创建时间", value: timeText(conversation, "created_at"))
          LabeledContent("最近更新", value: timeText(conversation, "updated_at"))
        }
        Section("消息记录") {
          let messages = result.list("messages")
          if messages.isEmpty { Text("暂无消息").foregroundStyle(.secondary) }
          ForEach(messages.indices, id: \.self) { index in
            let row = messages[index]
            VStack(alignment: .leading, spacing: 6) {
              Text(role(row.string("role")) + " · " + timeText(row, "created_at")).font(.caption).foregroundStyle(.secondary)
              Text(row.string("content")).textSelection(.enabled)
              let references = sources(row)
              if !references.isEmpty { Text("来源").font(.caption.bold()) }
              ForEach(references.indices, id: \.self) { index in source(references[index]) }
            }
          }
        }
        Section("附件") {
          let attachments = result.list("attachments")
          if attachments.isEmpty { Text("暂无附件").foregroundStyle(.secondary) }
          ForEach(attachments.indices, id: \.self) { index in
            let file = attachments[index]
            let size = ByteCountFormatter.string(fromByteCount: Int64(file.string("size")) ?? 0, countStyle: .file)
            LabeledContent(file.string("filename"), value: "\(size) · \(file.string("mime"))")
          }
        }
      } else { Button("加载对话") { operation.run { try await load() } } }
    }.navigationTitle(conversation.string("title").isEmpty ? "对话详情" : conversation.string("title"))
      .working(operation).onAppear { if result.isEmpty { operation.run { try await load() } } }
  }
  private func load() async throws { result = try await account.client.fetch("api/admin/conversations/" + id, ai: true) }
  private func role(_ value: String) -> String { ["user": "用户", "assistant": "助手", "system": "系统", "tool": "工具"][value] ?? value }
  private func sources(_ row: JSON) -> [Any] {
    guard let raw = row["sources"], !(raw is NSNull) else { return [] }
    let value: Any
    if let string = raw as? String {
      guard !string.clean.isEmpty else { return [] }
      value = (try? JSONSerialization.jsonObject(with: Data(string.utf8), options: .fragmentsAllowed)) ?? string
    } else { value = raw }
    if let object = value as? JSON, let list = object["sources"] as? [Any] { return list }
    return value as? [Any] ?? [value]
  }
  @ViewBuilder private func source(_ value: Any) -> some View {
    if let row = value as? JSON {
      let textbook = [row.string("subject"), row.string("volume"), row.string("chapter")].filter { !$0.isEmpty }.joined(separator: " · ")
      let title = !textbook.isEmpty ? textbook : (!row.string("title").isEmpty ? row.string("title") : row.string("url"))
      let label = (row.string("number").isEmpty ? "" : "[\(row.string("number"))] ") + (title.isEmpty ? "来源" : title)
      if let url = URL(string: row.string("url")), ["https", "http"].contains(url.scheme), url.host() != nil {
        Link(label, destination: url)
      } else { Text(label) }
    } else { Text(String(describing: value)) }
  }
}
