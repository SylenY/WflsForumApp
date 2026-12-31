import SwiftUI
import UniformTypeIdentifiers

@MainActor final class ForumAdminStore: ObservableObject {
  @Published private(set) var snapshot: AdminSnapshot?
  func reload(_ account: Account) async throws {
    let client = account.client
    let result = try await client.administration()
    guard account.client === client, account.member?.admin == true else { return }
    snapshot = result
  }
  func clear() { snapshot = nil }
}

struct ForumAdministration: View {
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  @StateObject private var operation = OperationState()
  private var snapshot: AdminSnapshot? { store.snapshot }
  var body: some View {
    Group {
      if account.member?.admin == true {
        Form {
          Section("茶馆设置") {
            if snapshot != nil {
              NavigationLink("基本设置") { AdminSettingsForm(title: "基本设置", fields: basics) }
              NavigationLink("外观") { AdminAppearance(fields: appearance) }
              NavigationLink("高级设置") { AdminSettingsForm(title: "高级设置", fields: advanced) }
              NavigationLink("邮件") { AdminMail() }
            } else {
              Button("读取管理设置") { operation.run { try await store.reload(account) } }
            }
          }
          Section("社区管理") {
            NavigationLink("茶友名录") { Directory() }
            NavigationLink("创建茶友账号") { CreateForumMember() }
            NavigationLink("用户组") { AdminGroups() }
            NavigationLink("板块与标签") { AdminTags() }
            if snapshot != nil { NavigationLink("权限") { AdminPermissions() } }
            NavigationLink("举报队列") { FlagQueue() }
          }
          if let snapshot {
            Section("系统维护") {
              NavigationLink("系统状态") { AdminStatus() }
              if !snapshot.payload.flag("announcementsDisabled") {
                NavigationLink("Flarum 公告") { AdminAnnouncements() }
              }
              if snapshot.payload.string("queueDriver") != "sync" {
                NavigationLink("后台任务") { AdminQueue() }
              }
              NavigationLink("扩展") { AdminExtensions() }
            }
          }
        }.inputForm().working(operation)
          .refreshable { operation.run { try await store.reload(account) } }
          .onAppear { if snapshot == nil { operation.run { try await store.reload(account) } } }
      } else { ContentUnavailableView("需要茶馆管理权限", systemImage: "lock") }
    }.navigationTitle("茶馆管理")
  }
  private var basics: [AdminField] {
    let a = snapshot?.payload ?? [:]
    var rows: [AdminField] = [.init("forum_title", "站点名称"), .init("forum_description", "站点简介", .paragraph),
       .init("welcome_title", "欢迎标题"), .init("welcome_message", "欢迎内容", .paragraph),
       .init("default_locale", "默认语言"), .init("show_language_selector", "显示语言选择器", .toggle),
       .init("default_route", "首页路径"), .init("allow_sign_up", "允许公开注册", .toggle)]
    rows += [.init("display_name_driver", "显示名称来源", .select(a["displayNameDrivers"] as? [String] ?? [])),
      .init("avatar_driver", "默认头像来源", .select(a["avatarDrivers"] as? [String] ?? []))]
    rows += a.obj("slugDrivers").keys.sorted().compactMap { id in
      guard let options = a.obj("slugDrivers")[id] as? [String], options.count > 1 else { return nil }
      return AdminField("slug_driver_" + id, "链接格式 · " + id, .select(options))
    }
    rows.append(.init("flarum-core.notify_admins_on_abandoned", "通知管理员有停止维护的扩展", .toggle))
    return rows
  }
  private let appearance: [AdminField] = [.init("theme_primary_color", "网页主色"), .init("theme_secondary_color", "网页辅色"),
    .init("theme_colored_header", "网页页眉着色", .toggle), .init("color_scheme", "网页配色", .select(["auto", "light", "dark"])),
    .init("allow_user_color_scheme", "允许茶友选择配色", .toggle), .init("show_theme_selector", "显示配色选择器", .toggle),
    .init("custom_header", "网页页眉 HTML", .paragraph), .init("custom_footer", "网页页脚 HTML", .paragraph),
    .init("custom_less", "网页自定义 Less 样式", .paragraph)]
  private var advanced: [AdminField] {
    let a = snapshot?.payload ?? [:]
    var rows = a.obj("searchDrivers").keys.sorted().map { id in
      AdminField("search_driver_" + id, "搜索驱动 · " + id,
                 .select(a.obj("searchDrivers")[id] as? [String] ?? []))
    }
    rows.append(.init("search_cjk_mode", "中文、日文和韩文搜索模式", .toggle))
    if a.string("dbDriver").lowercased().contains("postgre") { rows.append(.init("pgsql_search_configuration", "PostgreSQL 搜索配置")) }
    if a["maintenanceByConfig"] == nil || a["maintenanceByConfig"] is NSNull {
      rows += [.init("maintenance_mode", "站点维护模式", .select(["none", "low", "high"])),
               .init("safe_mode_extensions", "维护模式加载的扩展 ID", .paragraph)]
    }
    if a.string("queueDriver") == "database" {
      rows += ["retries": "重试次数", "memory": "内存上限", "timeout": "超时秒数", "rest": "任务间隔", "backoff": "重试等待"]
        .sorted(by: { $0.key < $1.key }).map { AdminField("database-queue." + $0.key, $0.value) }
    }
    if !a.flag("fontawesomeByConfig") {
      rows += [.init("fontawesome_source", "Font Awesome 来源", .select(["local", "cdn", "kit"])),
               .init("fontawesome_cdn_url", "Font Awesome CDN"), .init("fontawesome_kit_url", "Font Awesome Kit"),
               .init("fontawesome_forced_style", "Font Awesome 固定风格")]
    }
    return rows
  }
}

struct AdminField: Identifiable {
  enum Kind { case text, paragraph, toggle, select([String]), labels([String: String]), secret }
  let id: String
  let title: String
  let kind: Kind
  init(_ id: String, _ title: String, _ kind: Kind = .text) { self.id = id; self.title = title; self.kind = kind }
}

struct AdminValueField: View {
  let field: AdminField
  @Binding var value: String
  var body: some View {
    switch field.kind {
    case .toggle:
      Toggle(field.title, isOn: Binding(get: { ["1", "true", "on"].contains(value.lowercased()) }, set: { value = $0 ? "1" : "0" }))
    case .paragraph:
      TextField(field.title, text: $value, axis: .vertical).lineLimit(3...10)
    case .secret:
      SecureField(field.title, text: $value)
    case .select(let options):
      if options.isEmpty { TextField(field.title, text: $value) }
      else { picker(Dictionary(uniqueKeysWithValues: Set(options).map { ($0, $0) })) }
    case .labels(let labels): picker(labels)
    case .text: TextField(field.title, text: $value)
    }
  }
  private func picker(_ labels: [String: String]) -> some View {
    Picker(field.title, selection: $value) {
      if labels[value] == nil { Text(value.isEmpty ? "默认" : value).tag(value) }
      ForEach(labels.keys.sorted(), id: \.self) { key in Text(labels[key] ?? key).tag(key) }
    }
  }
}

struct AdminSettingsForm: View {
  let title: String
  let fields: [AdminField]
  var extensionID: String? = nil
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  @StateObject private var operation = OperationState()
  @State private var values: [String: String] = [:]
  @State private var baseline: [String: String] = [:]
  @State private var reset = false
  private var updates: [String: String] { values.filter { baseline[$0.key] != $0.value } }
  var body: some View {
    Form {
      Section(title) {
        ForEach(fields) { row in
          AdminValueField(field: row, value: Binding(get: { values[row.id] ?? "" }, set: { values[row.id] = $0 }))
        }
      }
      if title == "外观", let error = store.snapshot?.settings.string("custom_less_error"), !error.isEmpty {
        Section("样式编译错误") { Text(error).textSelection(.enabled) }
      }
      Section {
        Button("保存设置") { operation.run { try await save() } }.disabled(updates.isEmpty)
        if !fields.isEmpty { Button("恢复本页默认设置", role: .destructive) { reset = true } }
      }
    }.inputForm().navigationTitle(title).working(operation).onAppear { if values.isEmpty { reloadValues() } }
      .confirmationDialog("恢复本页默认设置？", isPresented: $reset, titleVisibility: .visible) {
        Button("恢复默认设置", role: .destructive) {
          operation.run {
            var body: JSON = ["keys": fields.map(\.id)]
            if let extensionID { body["extensionId"] = extensionID }
            _ = try await account.client.fetch("api/settings", body: body, method: "DELETE")
            try await store.reload(account)
            reloadValues()
          }
        }
      }
  }
  private func reloadValues() {
    let settings = store.snapshot?.settings ?? [:]
    baseline = Dictionary(uniqueKeysWithValues: fields.map { ($0.id, settings.string($0.id)) })
    values = baseline
  }
  private func save() async throws {
    var body = updates
    if let mode = body["color_scheme"], body["allow_user_color_scheme"] == nil { body["allow_user_color_scheme"] = mode == "auto" ? "1" : "0" }
    _ = try await account.client.fetch("api/settings", body: body)
    try await store.reload(account)
    reloadValues()
    await account.refresh()
  }
}

private struct AdminAppearance: View {
  let fields: [AdminField]
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  @StateObject private var operation = OperationState()
  @State private var imageKey = ""
  @State private var importing = false
  @State private var removing = false
  private let images = ["logo": "站点标志", "logo-dark-mode": "深色模式标志", "email-logo": "邮件标志", "favicon": "站点图标"]
  var body: some View {
    Form {
      NavigationLink("配色与自定义样式") { AdminSettingsForm(title: "外观", fields: fields) }
      ForEach(images.keys.sorted(), id: \.self) { key in
        Section(images[key] ?? key) {
          let setting = key.replacingOccurrences(of: "-", with: "_") + "_path"
          if let path = store.snapshot?.settings.string(setting), !path.isEmpty {
            LabeledContent("当前文件", value: path)
            Button("移除图片", role: .destructive) { imageKey = key; removing = true }
          }
          Button("上传图片") { imageKey = key; importing = true }
        }
      }
    }.inputForm().navigationTitle("外观").working(operation)
      .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
        let key = imageKey
        operation.run {
          let url = try result.get()
          let data = try Client.readFile(url, limit: 8 * 1_048_576)
          let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
          _ = try await account.client.multipart(DraftFile(filename: url.lastPathComponent, data: data), path: "api/" + key, field: key, mime: mime)
          try await store.reload(account)
        }
      }.confirmationDialog("移除此站点图片？", isPresented: $removing, titleVisibility: .visible) {
        Button("移除图片", role: .destructive) {
          operation.run { _ = try await account.client.fetch("api/" + imageKey, method: "DELETE"); try await store.reload(account) }
        }
      }
  }
}
