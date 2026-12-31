import SwiftUI

struct AdminBadges: View {
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var badges: [AdminRow] = []
  @State private var categories: [AdminRow] = []
  @State private var confirmDefaults = false
  private var collections: [AdminRow?] { [nil] + categories.map(Optional.some) }
  var body: some View {
    Form {
      Section {
        NavigationLink("新增徽章") { BadgeEditor(row: nil, category: false, categories: categories, saved: load) }
        NavigationLink("新增分类") { BadgeEditor(row: nil, category: true, categories: [], saved: load) }
        NavigationLink("重新计算与维护") { BadgeJobs(badges: badges) }
        Button("安装预设徽章") { confirmDefaults = true }
      }
      Section("徽章分类") {
        ForEach(Array(categories.enumerated()), id: \.element.id) { index, row in
          HStack {
            NavigationLink(row.data.string("name")) { BadgeEditor(row: row, category: true, categories: [], saved: load) }
            AdminOrderButtons(name: row.data.string("name"), index: index, count: categories.count) { reorder(categories, index, $0, type: "badge-categories") }
          }
        }
      }
      ForEach(collections, id: \.?.id) { category in
        let rows = badges.filter { $0.data.string("categoryId") == (category?.id ?? "") }
        Section(category?.data.string("name") ?? "未分类") {
          ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            HStack {
              NavigationLink(row.data.string("name")) { BadgeEditor(row: row, category: false, categories: categories, saved: load) }
              AdminOrderButtons(name: row.data.string("name"), index: index, count: rows.count) { reorder(rows, index, $0, type: "badges") }
            }
          }
        }
      }
    }.inputForm().navigationTitle("徽章管理").working(operation)
      .onAppear { operation.run { try await load() } }.refreshable { operation.run { try await load() } }
      .confirmationDialog("安装论坛的预设徽章？", isPresented: $confirmDefaults) {
        Button("安装") { operation.run { _ = try await account.client.fetch("api/badges/install-defaults", body: [:]); try await load() } }
      }
  }
  private func ordered(_ rows: [AdminRow]) -> [AdminRow] {
    rows.sorted { (Int($0.data.string("order")) ?? 0, $0.id) < (Int($1.data.string("order")) ?? 0, $1.id) }
  }
  private func load() async throws {
    async let a = account.client.adminRows("badges")
    async let b = account.client.adminRows("badge-categories")
    let (allBadges, allCategories) = try await (a, b)
    badges = ordered(allBadges); categories = ordered(allCategories)
  }
  private func reorder(_ rows: [AdminRow], _ index: Int, _ offset: Int, type: String) {
    var changed = rows
    changed.swapAt(index, index + offset)
    operation.run {
      let order: [JSON] = changed.enumerated().map { ["id": $0.element.id, "order": $0.offset] }
      _ = try await account.client.fetch("api/" + type + "/order", body: ["order": order]); try await load()
    }
  }
}

private struct BadgeCondition: Identifiable {
  var id = UUID()
  var metric = "post_count"
  var comparison = ">="
  var amount = "1"
}

private struct BadgeEditor: View {
  let row: AdminRow?
  let category: Bool
  let categories: [AdminRow]
  let saved: () async throws -> Void
  @EnvironmentObject private var account: Account
  @Environment(\.dismiss) private var dismiss
  @StateObject private var operation = OperationState()
  @State private var initialized = false
  @State private var fields: [String: String] = [:]
  @State private var active = true
  @State private var visible = true
  @State private var notify = true
  @State private var automatic = false
  @State private var logic = "AND"
  @State private var conditions: [BadgeCondition] = []
  @State private var useDates = false
  @State private var startEnabled = false
  @State private var endEnabled = false
  @State private var start = Date()
  @State private var end = Date()
  @State private var tags: [AdminRow] = []
  @State private var groups: [AdminRow] = []
  @State private var deleting = false
  private let metrics = ["post_count": "发帖数", "discussion_count": "讨论数", "edit_count": "编辑次数", "member_days": "注册天数", "has_avatar": "已设置头像", "has_bio": "已设置简介", "has_nickname": "已设置昵称", "likes_received": "收到点赞", "likes_given": "给出点赞", "tag_posts": "指定板块发帖数", "best_answers_received": "最佳答案数", "files_uploaded": "上传文件数", "polls_created": "发起投票数", "polls_voted": "参与投票数", "private_discussions_created": "私密讨论数", "reactions_received": "收到回应", "reactions_given": "给出回应", "upvotes_received": "收到赞成票", "upvotes_given": "给出赞成票", "downvotes_received": "收到反对票", "downvotes_given": "给出反对票"]
  var body: some View {
    Form {
      Section("基本信息") {
        TextField("名称", text: bind("name"))
        TextField("网址短名", text: bind("slug"))
        TextField("说明", text: bind("description"), axis: .vertical).lineLimit(2...5)
        Toggle("启用", isOn: $active)
        if !category {
          Picker("分类", selection: bind("categoryId")) {
            Text("未分类").tag("")
            ForEach(categories) { Text($0.data.string("name")).tag($0.id) }
          }
          TextField("图标（Font Awesome 类名）", text: bind("icon"))
          TextField("图标颜色", text: bind("iconColor"))
          TextField("背景颜色", text: bind("backgroundColor"))
          Toggle("公开显示", isOn: $visible)
        }
      }
      if !category {
        trigger
        Section("授予后的操作") {
          Toggle("通知茶友", isOn: $notify)
          Picker("加入用户组", selection: bind("add_to_group")) {
            Text("无需调整").tag("")
            ForEach(groups) { Text($0.data.string("nameSingular")).tag($0.id) }
          }
        }
        if let row { NavigationLink("授予与撤销徽章") { BadgeGrants(badge: row) } }
      }
      Button("保存") { operation.run { try await save() } }.disabled(fields["name", default: ""].clean.isEmpty)
      if row != nil { Button("删除", role: .destructive) { deleting = true } }
    }.inputForm().navigationTitle(category ? "徽章分类" : "编辑徽章").working(operation)
      .task { if !initialized { operation.run { try await initialize() } } }
      .confirmationDialog("确定删除？", isPresented: $deleting) {
        Button("删除", role: .destructive) { operation.run {
          guard let row else { return }
          _ = try await account.client.fetch("api/" + resource + "/" + row.id, method: "DELETE"); try await saved(); dismiss()
        } }
      }
  }
  private var trigger: some View {
    Section("自动授予") {
      Toggle("使用自动条件", isOn: $automatic)
      if automatic {
        Picker("条件组合", selection: $logic) { Text("满足全部").tag("AND"); Text("满足任一").tag("OR") }
        ForEach($conditions) { $condition in
          Picker("统计项", selection: $condition.metric) {
            ForEach(metrics.keys.sorted(), id: \.self) { Text(metrics[$0] ?? $0).tag($0) }
          }
          if !condition.metric.hasPrefix("has_") {
            Picker("比较", selection: $condition.comparison) { ForEach([">=", "<=", "==", ">", "<", "!="], id: \.self) { Text($0).tag($0) } }
            TextField("目标数量", text: $condition.amount)
          }
          Button("移除此条件", role: .destructive) { let id = condition.id; conditions.removeAll { $0.id == id } }
        }
        Button("添加条件") { conditions.append(BadgeCondition()) }
        if conditions.contains(where: { $0.metric == "tag_posts" }) {
          Picker("统计板块", selection: bind("tag_id")) { Text("请选择").tag(""); ForEach(tags) { Text($0.data.string("name")).tag($0.id) } }
        }
        Toggle("限制统计日期", isOn: $useDates)
        if useDates {
          Toggle("设定起始日期", isOn: $startEnabled)
          if startEnabled { DatePicker("起始日期", selection: $start, displayedComponents: .date) }
          Toggle("设定结束日期", isOn: $endEnabled)
          if endEnabled { DatePicker("结束日期", selection: $end, displayedComponents: .date) }
        }
      }
    }
  }
  private var resource: String { category ? "badge-categories" : "badges" }
  private func bind(_ key: String) -> Binding<String> { Binding(get: { fields[key, default: ""] }, set: { fields[key] = $0 }) }
  private func initialize() async throws {
    let data = row?.data ?? [:]
    for key in ["name", "slug", "description", "iconColor", "backgroundColor", "categoryId"] { fields[key] = data.string(key) }
    fields["icon"] = row == nil ? "fas fa-award" : data.string("icon")
    active = row == nil || data.flag(category ? "isEnabled" : "isActive")
    visible = row == nil || data.flag("isVisible")
    let actions = data.obj("actions")
    notify = actions["send_notification"] == nil || actions.flag("send_notification")
    fields["add_to_group"] = actions.string("add_to_group")
    let config = data.obj("triggerConfig")
    automatic = !config.isEmpty
    logic = config.string("logic") == "OR" ? "OR" : "AND"
    conditions = config.list("conditions").map { BadgeCondition(metric: $0.string("metric"), comparison: $0.string("operator"), amount: $0.string("value")) }
    fields["tag_id"] = config.string("tag_id")
    let range = config.obj("date_range")
    let formatter = ISO8601DateFormatter()
    let starting = formatter.date(from: range.string("start")) ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(range.string("start")))
    let ending = formatter.date(from: range.string("end")) ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(range.string("end")))
    if let starting { start = starting; startEnabled = true }
    if let ending { end = ending; endEnabled = true }
    useDates = startEnabled || endEnabled
    if !category {
      async let a = account.client.adminRows("tags")
      async let b = account.client.adminRows("groups")
      let result = try await (a, b); tags = result.0; groups = result.1.filter { $0.id != "2" }
    }
    initialized = true
  }
  private func save() async throws {
    var data: JSON = ["name": fields["name", default: ""].clean, "slug": fields["slug", default: ""].clean, "description": fields["description", default: ""]]
    data[category ? "isEnabled" : "isActive"] = active
    if !category {
      for key in ["icon", "iconColor", "backgroundColor"] { data[key] = fields[key, default: ""] }
      data["isVisible"] = visible
      data["categoryId"] = Int(fields["categoryId", default: ""]).map { $0 as Any } ?? NSNull()
      var actions: JSON = ["send_notification": notify]
      if let group = Int(fields["add_to_group", default: ""]) { actions["add_to_group"] = group }
      data["actions"] = actions
      if automatic {
        guard !conditions.isEmpty else { throw TeaError("请添加至少一条自动授予条件") }
        let rules: [JSON] = try conditions.map { rule in
          if rule.metric.hasPrefix("has_") { return ["metric": rule.metric, "operator": "==", "value": 1] }
          guard let n = Int(rule.amount.clean), n >= 0 else { throw TeaError("请输入有效的目标数量") }
          return ["metric": rule.metric, "operator": rule.comparison, "value": n]
        }
        var config: JSON = ["logic": logic, "conditions": rules]
        if conditions.contains(where: { $0.metric == "tag_posts" }) {
          guard let tag = Int(fields["tag_id", default: ""]) else { throw TeaError("请选择要统计的板块") }
          config["tag_id"] = tag
        }
        if useDates && (startEnabled || endEnabled) {
          guard !startEnabled || !endEnabled || start <= end else { throw TeaError("结束日期必须晚于起始日期") }
          config["date_range"] = ["start": startEnabled ? start.ISO8601Format() : "", "end": endEnabled ? end.ISO8601Format() : ""]
        }
        data["triggerConfig"] = config
      } else { data["triggerConfig"] = NSNull() }
    }
    try await account.client.adminSave(resource, id: row?.id, fields: data); try await saved(); dismiss()
  }
}

private struct BadgeGrants: View {
  let badge: AdminRow
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var query = ""
  @State private var reason = ""
  @State private var members: [AdminRow] = []
  @State private var target: AdminRow?
  @State private var revoke: String?
  @State private var revision = 0
  var body: some View {
    List {
      Section("授予徽章") {
        TextField("搜索茶友", text: $query).onSubmit(search)
        Button("搜索", action: search).disabled(query.clean.isEmpty)
        TextField("授予原因（选填）", text: $reason)
        ForEach(members) { row in Button(row.data.string("displayName")) { target = row } }
      }
      Section("已获得该徽章的茶友") {
        Pages(path: "user-badges", params: ["filter[badge]": badge.id, "include": "user"], empty: "暂无茶友获得此徽章", revision: revision) { row in
          let ref = row.data.relation("user").obj("data")
          let user = row.document.resource(ref)?.attrs ?? [:]
          HStack {
            Text(user.string("displayName").isEmpty ? "茶友 #" + ref.string("id") : user.string("displayName"))
            Spacer()
            Button("撤销", role: .destructive) { revoke = row.id }.buttonStyle(.borderless)
          }
        }
      }
    }.navigationTitle(badge.data.string("name")).working(operation)
      .confirmationDialog("向该茶友授予徽章？", isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } })) {
        if let target { Button("授予") { operation.run {
          try await account.client.adminSave("user-badges", fields: ["userId": target.id, "badgeId": badge.id, "reason": reason.clean.isEmpty ? NSNull() as Any : reason.clean]); revision += 1
        } } }
      }.confirmationDialog("撤销这条授予记录？", isPresented: Binding(get: { revoke != nil }, set: { if !$0 { revoke = nil } })) {
        if let revoke { Button("撤销", role: .destructive) { operation.run {
          _ = try await account.client.fetch("api/user-badges/" + revoke, method: "DELETE"); revision += 1
        } } }
      }
  }
  private func search() { operation.run {
    let result = try await account.client.fetch("api/users", ["filter[q]": query.clean, "page[limit]": "20"])
    members = result.list("data").map(AdminRow.init)
  } }
}

private struct BadgeJobs: View {
  let badges: [AdminRow]
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var badge = ""
  @State private var user = ""
  @State private var noRevoke = false
  @State private var actions = false
  @State private var confirm = false
  @State private var jobs: [AdminRow] = []
  @State private var command: String?
  @State private var result = ""
  var body: some View {
    Form {
      Section("重新计算") {
        Picker("徽章", selection: $badge) { Text("全部").tag(""); ForEach(badges) { Text($0.data.string("name")).tag($0.id) } }
        TextField("茶友 ID（留空处理全站）", text: $user)
        Toggle("保留已发放的徽章", isOn: $noRevoke)
        Toggle("重新执行授予操作", isOn: $actions)
        Button("重新计算") { confirm = true }.disabled(!user.clean.isEmpty && Int(user.clean) == nil)
        Button("同步徽章人数") { operation.run {
          _ = try await account.client.fetch("api/badges/sync-counts", body: [:]); result = "已同步徽章人数"
        } }
        if !result.isEmpty { Text(result) }
      }
      Section("任务记录") {
        Button("刷新任务") { operation.run { try await load() } }
        ForEach(jobs) { row in
          LabeledContent("任务 #" + row.id, value: row.raw.string("status"))
          if ["running", "pending"].contains(row.raw.string("status")) || row.raw.flag("isStuck") {
            Button("取消任务 #" + row.id, role: .destructive) { command = row.id }
          }
        }
      }
    }.inputForm().working(operation).navigationTitle("徽章维护").onAppear { operation.run { try await load() } }
      .confirmationDialog("提交重新计算任务？", isPresented: $confirm) {
        Button("重新计算") { operation.run {
          var data: JSON = ["noRevoke": noRevoke, "reapplyActions": actions]
          if let id = Int(badge) { data["badgeId"] = id }
          if let id = Int(user.clean) { data["userId"] = id }
          let response = try await account.client.fetch("api/badges/recalculate", body: data)
          result = response.string("message").isEmpty ? "已提交重新计算请求" : response.string("message")
          try await load()
        } }
      }.confirmationDialog("变更徽章任务状态？", isPresented: Binding(get: { command != nil }, set: { if !$0 { command = nil } })) {
        if let command {
          Button("取消任务", role: .destructive) { change(command) }
          if jobs.first(where: { $0.id == command })?.raw.flag("isStuck") == true {
            Button("强制取消", role: .destructive) { change(command, force: true) }
            Button("标记为失败", role: .destructive) { change(command, force: true, fail: true) }
          }
        }
      }
  }
  private func change(_ id: String, force: Bool = false, fail: Bool = false) { operation.run {
    _ = try await account.client.fetch("api/badges/recalculate/cancel", body: ["id": id, "force": force, "markFailed": fail]); try await load()
  } }
  private func load() async throws { jobs = try await account.client.fetch("api/badges/recalculate/jobs").list("jobs").map(AdminRow.init) }
}
