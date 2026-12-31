import SwiftUI

struct AdminStatus: View {
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  @StateObject private var operation = OperationState()
  @State private var clear = false
  @State private var result = ""
  private var data: JSON { store.snapshot?.payload ?? [:] }
  var body: some View {
    Form {
      Section("服务状态") {
        ForEach([("phpVersion", "PHP"), ("dbDriver", "数据库驱动"), ("dbVersion", "数据库版本"), ("schedulerStatus", "定时任务"),
          ("queueDriver", "任务队列"), ("sessionDriver", "会话存储"), ("debugEnabled", "调试模式")], id: \.0) { key, label in
          if !data.string(key).isEmpty { LabeledContent(label, value: data.string(key)) }
        }
        if data.flag("dbDriverMismatch") { Text("数据库驱动与服务器类型不一致").foregroundStyle(.orange) }
        if !data.obj("dbVersionStatus").isEmpty {
          let status = data.obj("dbVersionStatus")
          LabeledContent("数据库版本状态", value: status.string("status"))
          if !status.string("recommended").isEmpty { LabeledContent("建议版本", value: status.string("recommended")) }
        }
        ForEach(data.obj("dbOptions").keys.sorted(), id: \.self) { key in LabeledContent(key, value: data.obj("dbOptions").string(key)) }
      }
      Section("站点统计") {
        let stats = data.obj("modelStatistics")
        ForEach(stats.keys.sorted(), id: \.self) { key in
          LabeledContent(["users": "茶友", "discussions": "讨论", "posts": "帖子"][key] ?? key, value: stats.obj(key).string("total"))
        }
      }
      Section("维护") {
        Button("刷新状态") { operation.run { try await store.reload(account) } }
        Button("清除站点缓存", role: .destructive) { clear = true }
        Button("检查停止维护的扩展") { operation.run {
          let response = try await account.client.fetch("api/extensions/abandoned/sync", body: [:]); try await store.reload(account)
          result = "检查完成 · \(response.string("count")) 个扩展"
        } }
        if !result.isEmpty { Text(result).foregroundStyle(.secondary).accessibilityAddTraits(.updatesFrequently) }
      }
    }.inputForm().navigationTitle("系统状态").working(operation)
      .confirmationDialog("清除整个茶馆的缓存？", isPresented: $clear, titleVisibility: .visible) {
        Button("清除站点缓存", role: .destructive) { operation.run {
          _ = try await account.client.fetch("api/cache", method: "DELETE"); result = "缓存已清除"
        } }
      }
  }
}

struct AdminAnnouncements: View {
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var rows: [JSON] = []
  @State private var loaded = false
  var body: some View {
    List {
      Button("重新获取公告") { operation.run { try await refresh(force: true) } }
      if loaded && rows.isEmpty { ContentUnavailableView("暂无公告", systemImage: "megaphone") }
      ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
        VStack(alignment: .leading, spacing: 6) {
          Label(row.string("title").decodedEntities, systemImage: row.flag("isSticky") ? "pin" : "megaphone").font(.headline)
          Text(row.string("excerpt").decodedEntities)
          Text([row.string("authorName"), row.string("createdAt").isoDate?.formatted(date: .abbreviated, time: .omitted) ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
            .font(.caption).foregroundStyle(.secondary)
          if let url = row.string("url").secureURL, url.host == "discuss.flarum.org" {
            Link("阅读 Flarum 官方公告", destination: url)
          }
        }.padding(.vertical, 5)
      }
    }.navigationTitle("Flarum 公告").working(operation).onAppear { if !loaded { operation.run { try await refresh() } } }
      .refreshable { operation.run { try await refresh(force: true) } }
  }
  private func refresh(force: Bool = false) async throws {
    rows = try await account.client.fetchRows("api/flarum/announcements", force ? ["bust": "1"] : [:]); loaded = true
  }
}

struct AdminQueue: View {
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  @StateObject private var operation = OperationState()
  @State private var stats: JSON = [:]
  @State private var jobs: [AdminRow] = []
  @State private var deleteID = ""
  @State private var confirmDelete = false
  @State private var confirmRetryAll = false
  private var paused: [String] { store.snapshot?.payload["pausedQueues"] as? [String] ?? [] }
  private var queueNames: [String] {
    Set((store.snapshot?.payload["knownQueues"] as? [String] ?? []) + paused + Array(stats.obj("queues").keys)).sorted()
  }
  var body: some View {
    Form {
      Section("队列概览") {
        let totals = stats.obj("totals")
        LabeledContent("等待处理", value: totals.string("pending"))
        LabeledContent("处理当中", value: totals.string("reserved"))
        LabeledContent("处理失败", value: totals.string("failed"))
        Button("刷新状态") { operation.run { try await refresh() } }
      }
      Section("各队列") {
        ForEach(queueNames, id: \.self) { name in
          let status = stats.obj("queues").obj(name)
          HStack {
            VStack(alignment: .leading) {
              Text(name)
              Text(paused.contains(name) ? "已暂停" : "等待 \(status.string("pending").isEmpty ? "0" : status.string("pending")) · 处理 \(status.string("reserved").isEmpty ? "0" : status.string("reserved"))")
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(paused.contains(name) ? "恢复" : "暂停") { operation.run {
              _ = try await account.client.fetch("api/queue/pause", body: ["queue": name, "paused": !paused.contains(name)])
              try await store.reload(account); try await refresh()
            } }.buttonStyle(.borderless)
          }
        }
      }
      Section("失败任务") {
        if jobs.isEmpty { Text("暂无失败任务").foregroundStyle(.secondary) }
        if !jobs.isEmpty { Button("重试全部失败任务") { confirmRetryAll = true } }
        ForEach(jobs) { job in
          DisclosureGroup(job.raw.string("name")) {
            LabeledContent("队列", value: job.raw.string("queue"))
            LabeledContent("失败时间", value: job.raw.string("failed_at"))
            Text(job.raw.string("exception")).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            Button("重试此任务") { operation.run {
              _ = try await account.client.fetch("api/queue/failed/" + job.id + "/retry", body: [:]); try await refresh()
            } }
            Button("删除失败记录", role: .destructive) { deleteID = job.id; confirmDelete = true }
          }
        }
      }
    }.inputForm().navigationTitle("后台任务").working(operation)
      .onAppear { if stats.isEmpty { operation.run { try await refresh() } } }
      .confirmationDialog("删除这条失败记录？", isPresented: $confirmDelete, titleVisibility: .visible) {
        Button("删除失败记录", role: .destructive) { operation.run {
          _ = try await account.client.fetch("api/queue/failed/" + deleteID, method: "DELETE"); try await refresh()
        } }
      }.confirmationDialog("重试所有失败任务？", isPresented: $confirmRetryAll, titleVisibility: .visible) {
        Button("重试全部") { operation.run {
          _ = try await account.client.fetch("api/queue/failed/retry", body: [:]); try await refresh()
        } }
      }
  }
  private func refresh() async throws {
    async let counts = account.client.fetch("api/queue/stats")
    async let failed = account.client.fetch("api/queue/failed")
    let (summary, list) = try await (counts, failed)
    stats = summary; jobs = list.list("data").map(AdminRow.init)
  }
}

struct AdminMail: View {
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  @StateObject private var operation = OperationState()
  @State private var schema: JSON = [:]
  @State private var original: [String: String] = [:]
  @State private var values: [String: String] = [:]
  @State private var result = ""
  @State private var confirm = false
  private var driver: String { values["mail_driver"] ?? "" }
  private var fields: [AdminField] {
    let drivers = schema.obj("fields")
    let properties = drivers.obj(driver)
    return [.init("mail_from", "邮件发件地址"), .init("mail_format", "邮件格式", .labels(["multipart": "多部分", "plain": "纯文本", "html": "HTML"])),
      .init("mail_driver", "发送驱动", .select(drivers.keys.sorted()))] + properties.keys.sorted().map { field in
      let key = field.hasPrefix("mail_") ? field : "mail_" + field
      let kind: AdminField.Kind
      if field.localizedCaseInsensitiveContains("password") || field.localizedCaseInsensitiveContains("secret") || field.localizedCaseInsensitiveContains("key") || field.localizedCaseInsensitiveContains("token") { kind = .secret }
      else if let options = properties[field] as? [String: String] { kind = .labels(options) }
      else if properties[field] is Bool { kind = .toggle }
      else { kind = .text }
      return AdminField(key, ["mail_host": "服务器地址", "mail_port": "端口", "mail_username": "用户名", "mail_password": "密码", "mail_encryption": "加密方式"][key] ?? key, kind)
    }
  }
  private var updates: [String: String] { values.filter { original[$0.key] != $0.value } }
  var body: some View {
    Form {
      if !schema.isEmpty {
        Section("发送配置") {
          ForEach(fields) { field in
            AdminValueField(field: field, value: Binding(get: { values[field.id] ?? "" }, set: { values[field.id] = $0 }))
          }
          Button("保存邮件设置") { operation.run {
            _ = try await account.client.fetch("api/settings", body: updates); try await store.reload(account); try await refresh()
          } }.disabled(updates.isEmpty)
        }
        let errors = schema.obj("errors")
        if !errors.isEmpty {
          Section("服务端验证") {
            ForEach(errors.keys.sorted(), id: \.self) { key in
              ForEach(errors[key] as? [String] ?? [errors.string(key)], id: \.self) { Text($0) }
            }
          }
        }
        Section("发送测试") {
          Button("向我的管理员邮箱发送测试邮件") { confirm = true }.disabled(!schema.flag("sending") || !updates.isEmpty)
          if !result.isEmpty { Text(result).foregroundStyle(.secondary) }
        }
      }
      Button("重新读取邮件配置") { operation.run { try await refresh() } }.disabled(!updates.isEmpty)
    }.inputForm().navigationTitle("邮件").working(operation).onAppear { if schema.isEmpty { operation.run { try await refresh() } } }
      .confirmationDialog("向你的管理员邮箱发送一封测试邮件？", isPresented: $confirm, titleVisibility: .visible) {
        Button("发送测试邮件") { operation.run {
          _ = try await account.client.fetch("api/mail/test", body: [:]); result = "测试邮件已提交发送"
        } }
      }
  }
  private func refresh() async throws {
    schema = try await account.client.fetch("api/mail/settings").obj("data").attrs
    let settings = store.snapshot?.settings ?? [:]
    original = settings.keys.filter { $0.hasPrefix("mail_") }.reduce(into: [:]) { $0[$1] = settings.string($1) }
    values = original
  }
}
