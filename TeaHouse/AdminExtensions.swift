import SwiftUI
import UniformTypeIdentifiers

struct AdminExtensions: View {
  @EnvironmentObject private var store: ForumAdminStore
  @State private var search = ""
  private var ids: [String] {
    let all = store.snapshot?.extensions ?? [:]
    let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
    return all.keys.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) || all.obj($0).obj("extra").obj("flarum-extension").string("title").localizedCaseInsensitiveContains(query) }.sorted()
  }
  var body: some View {
    List {
      Section { NavigationLink("排查扩展冲突") { AdminExtensionBisect() } }
      ForEach([true, false], id: \.self) { enabled in
        Section(enabled ? "已启用" : "未启用") {
          ForEach(ids.filter { store.snapshot?.enabled.contains($0) == enabled }, id: \.self) { id in
            let item = store.snapshot?.extensions.obj(id) ?? [:]
            NavigationLink { AdminExtensionDetail(id: id) } label: {
              VStack(alignment: .leading, spacing: 4) {
                Text(extensionTitle(item, id))
                Text([id, item.string("version")].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
              }
            }
          }
        }
      }
    }.searchable(text: $search, prompt: "搜索扩展").navigationTitle("扩展")
  }
}

private func extensionTitle(_ item: JSON, _ id: String) -> String {
  let title = item.obj("extra").obj("flarum-extension").string("title")
  return title.isEmpty ? id : title
}

private struct AdminExtensionDetail: View {
  let id: String
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  @StateObject private var operation = OperationState()
  @State private var command: String?
  private var item: JSON { store.snapshot?.extensions.obj(id) ?? [:] }
  private var enabled: Bool { store.snapshot?.enabled.contains(id) == true }
  private var bisecting: Bool { !(store.snapshot?.settings.string("extension_bisect_state") ?? "").isEmpty }
  var body: some View {
    Form {
      Section("扩展信息") {
        LabeledContent("扩展 ID", value: id)
        LabeledContent("版本", value: item.string("version"))
        if !item.string("description").isEmpty { Text(item.string("description")) }
        if item.flag("abandoned") { Label("已停止维护", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
        let required = item["extensionDependencyIds"] as? [String] ?? []
        if !required.isEmpty { LabeledContent("依赖", value: required.joined(separator: ", ")) }
        NavigationLink("使用说明") { AdminExtensionReadme(id: id) }
        ForEach(item.obj("links").keys.sorted(), id: \.self) { key in
          if let url = item.obj("links").string(key).secureURL { Link(key, destination: url) }
        }
      }
      if enabled {
        let fields = extensionSettings(id, payload: store.snapshot?.payload ?? [:])
        Section("扩展设置") {
          if !fields.isEmpty { NavigationLink("常规设置") { AdminSettingsForm(title: extensionTitle(item, id), fields: fields, extensionID: id) } }
          specialPages
        }
      }
      Section("状态") {
        Button(enabled ? "停用扩展" : "启用扩展", role: enabled ? .destructive : nil) { command = enabled ? "停用扩展" : "启用扩展" }
          .disabled(bisecting)
        if !enabled && item.flag("hasMigrations") {
          Button("清除扩展数据", role: .destructive) { command = "清除扩展数据" }.disabled(bisecting)
        }
        if bisecting { Text("扩展冲突排查结束后可管理扩展状态。").font(.caption).foregroundStyle(.secondary) }
      }
    }.inputForm().navigationTitle(extensionTitle(item, id)).working(operation)
      .confirmationDialog(command ?? "管理扩展", isPresented: Binding(get: { command != nil }, set: { if !$0 { command = nil } }), titleVisibility: .visible) {
        if let command {
          Button(command, role: command == "启用扩展" ? nil : .destructive) { operation.run {
            let path = "api/extensions/" + id
            if command == "清除扩展数据" { _ = try await account.client.fetch(path, method: "DELETE") }
            else { _ = try await account.client.fetch(path, body: ["enabled": command == "启用扩展"], method: "PATCH") }
            try await store.reload(account)
            await account.refresh()
          } }
        }
      } message: { if command == "清除扩展数据" { Text("将撤销扩展的数据库迁移，可能永久删除相关数据。") } }
  }
  @ViewBuilder private var specialPages: some View {
    switch id {
    case "flarum-tags": NavigationLink("板块与标签") { AdminTags() }
    case "flarum-audit": NavigationLink("审计记录") { AdminAudit() }
    case "flarum-statistics": NavigationLink("站点统计") { AdminStatistics() }
    case "fof-badges": NavigationLink("徽章管理") { AdminBadges() }
    case "fof-seo": NavigationLink("索引与健康检查") { AdminSEO() }
    case "fof-pwa": NavigationLink("网页应用图标与推送") { AdminPWA() }
    case "fof-upload": NavigationLink("上传规则和适配器") { AdminUploads() }
    case "fof-gamification": NavigationLink("等级与排行榜") { AdminRanks() }
    case "ernestdefoe-opensearch": NavigationLink("连接状态与搜索索引") { AdminSearchIndex() }
    case "fof-sitemap": NavigationLink("生成站点地图") { AdminSitemap() }
    default: EmptyView()
    }
  }
}

private struct AdminExtensionReadme: View {
  let id: String
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var content: String?
  var body: some View {
    ScrollView {
      if let content {
        if content.isEmpty { ContentUnavailableView("没有使用说明", systemImage: "doc") }
        else { Text(content).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding() }
      }
    }.navigationTitle("使用说明").working(operation).onAppear {
      if content == nil { operation.run {
        content = try await account.client.fetch("api/extension-readmes/" + id).obj("data").obj("attributes").string("content").plain
      } }
    }
  }
}

private struct AdminExtensionBisect: View {
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  @StateObject private var operation = OperationState()
  @State private var confirmStart = false
  @State private var result: JSON = [:]
  private var active: Bool { !(store.snapshot?.settings.string("extension_bisect_state") ?? "").isEmpty }
  var body: some View {
    Form {
      Section("排查扩展冲突") {
        Text("茶馆会逐次调整启用的扩展。每次测试后，请记录原问题是否仍然出现。结束排查会还原初始扩展状态。")
        if active {
          if result.string("extension").isEmpty {
            Button("仍然出现") { operation.run { try await submit(["issue": true]) } }
            Button("已经消失") { operation.run { try await submit(["issue": false]) } }
          }
          Button("结束排查并还原", role: .destructive) { operation.run { try await submit(["issue": NSNull(), "end": true]) } }
        } else { Button("开始排查") { confirmStart = true } }
      }
      if !result.isEmpty {
        Section("排查结果") {
          if !result.string("extension").isEmpty { LabeledContent("疑似扩展", value: result.string("extension")) }
          if !result.string("stepsLeft").isEmpty { LabeledContent("剩余步骤", value: result.string("stepsLeft")) }
          if let enabled = result["relevantEnabled"] as? [String], !enabled.isEmpty { LabeledContent("测试中启用", value: enabled.joined(separator: "、")) }
          if let disabled = result["relevantDisabled"] as? [String], !disabled.isEmpty { LabeledContent("测试中关闭", value: disabled.joined(separator: "、")) }
        }
      }
    }.inputForm().navigationTitle("排查扩展冲突").working(operation)
      .confirmationDialog("暂时调整站点扩展？", isPresented: $confirmStart, titleVisibility: .visible) {
        Button("开始排查") { operation.run { try await submit(["issue": true, "end": false]) } }
      }
  }
  private func submit(_ body: JSON) async throws {
    result = try await account.client.fetch("api/extension-bisect", body: body)
    try await store.reload(account)
    await account.refresh()
  }
}

private func extensionSettings(_ id: String, payload: JSON) -> [AdminField] {
  typealias F = AdminField
  func prefixed(_ rows: [(String, String, F.Kind)]) -> [F] { rows.map { F(id + "." + $0.0, $0.1, $0.2) } }
  switch id {
  case "flarum-audit": return prefixed([("limitedActions", "限制可见的操作（逗号分隔）", .paragraph), ("limitedIpAddress", "限制 IP 地址可见范围", .toggle)])
  case "flarum-flags": return prefixed([("guidelines_url", "举报指南网址", .text), ("can_flag_own", "允许举报自己的帖子", .toggle)])
  case "flarum-mentions": return prefixed([("allow_username_format", "允许用户名格式的提及", .toggle)])
  case "flarum-emoji": return prefixed([("cdn", "表情图片 CDN", .text)])
  case "flarum-realtime": return prefixed([("typing-indicator", "显示输入状态", .toggle), ("index-typing-indicator", "列表显示输入状态", .toggle), ("index-typing-indicator-restricted", "限制列表的状态推送", .toggle), ("release-discussion-updates", "实时推送帖子更新", .toggle), ("release-discussion-updates-interval", "列表更新间隔", .text), ("notification-toast-dismiss-after", "通知提示消失时间", .text)])
  case "fof-user-bio": return prefixed([("maxLength", "简介字数上限", .text), ("maxLines", "简介行数上限", .text)])
  case "fof-user-directory": return [F("fof-user-directory-link", "显示茶友名录入口", .toggle)] + prefixed([("use-small-cards", "使用紧凑卡片", .toggle), ("disable-global-search-source", "全站搜索中隐藏名录", .toggle), ("link-group-mentions", "群组提及链接到名录", .toggle), ("default-sort", "默认排序", .select(Array((payload.obj("sortMaps").obj("users") as? [String:String] ?? [:]).values).sorted()))])
  case "fof-polls": return prefixed([("enableDiscussionPolls", "允许讨论内投票", .toggle), ("enableGlobalPolls", "允许全站投票", .toggle), ("enablePollGroups", "启用投票分组", .toggle), ("optionsColorBlend", "混合选项颜色", .toggle), ("maxOptions", "最大选项数", .text), ("image_width", "图片宽度", .text), ("image_height", "图片高度", .text), ("maxImageUploadSize", "图片大小上限（KB）", .text)])
  case "fof-pwa": return prefixed([("longName", "完整名称", .text), ("shortName", "缩写名称", .text), ("themeColor", "主题色", .text), ("backgroundColor", "背景色", .text), ("display", "显示模式", .select(["standalone", "fullscreen", "minimal-ui", "browser"])), ("orientation", "屏幕方向", .select(["any", "natural", "landscape", "landscape-primary", "landscape-secondary", "portrait", "portrait-primary", "portrait-secondary"])), ("windowControlsOverlay", "标题栏叠加", .toggle), ("shareButtons", "显示分享按钮", .toggle), ("debug", "调试日志", .toggle), ("pushNotificationTtl", "推送有效时间（秒）", .text), ("userMaxSubscriptions", "每人订阅上限", .text)])
  case "fof-sitemap": return prefixed([("mode", "生成方式", .select(["run", "cache", "multi_file"])), ("frequency", "更新频率", .select(["hourly", "daily", "weekly"])), ("excludeUsers", "排除用户主页", .toggle), ("excludeTags", "排除标签页", .toggle), ("model.user.comments.minimum_item_threshold", "主页最少发帖数", .text), ("model.tags.discussion.minimum_item_threshold", "标签最少讨论数", .text), ("include_priority", "包含优先级", .toggle), ("include_changefreq", "包含更新频率", .toggle), ("riskyPerformanceImprovements", "启用性能优化", .toggle)])
  case "fof-gamification": return prefixed([("iconName", "投票图标", .text), ("iconNameAlt", "备用图标", .text), ("showVotesOnDiscussionPage", "在讨论中显示票数", .toggle), ("useAlternateLayout", "使用备用布局", .toggle), ("upVotesOnly", "只允许赞成票", .toggle), ("altPostVotingUi", "使用备用投票控件", .toggle), ("blockedUsers", "限制投票的茶友", .text), ("rankAmt", "展示等级数", .text), ("firstPostOnly", "只在首帖投票", .toggle), ("allowSelfVotes", "允许给自己投票", .toggle)])
  case "ernestdefoe-opensearch": return prefixed([("url", "服务地址", .text), ("username", "服务账号", .text), ("password", "服务密码", .secret), ("index_prefix", "索引前缀", .text)])
  default: return []
  }
}
