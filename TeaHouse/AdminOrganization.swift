import SwiftUI

struct AdminRow: Identifiable {
  let raw: JSON
  var id: String { raw.string("id") }
  var data: JSON { raw.attrs }
}

extension Client {
  func adminRows(_ type: String, query: [String: String] = [:]) async throws -> [AdminRow] {
    var page: [String: String] = [:]
    var rows: [AdminRow] = []
    var seen = Set<String>()
    repeat {
      let key = page.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
      guard seen.insert(key).inserted else { throw TeaError("服务返回了重复分页，请刷新后重试") }
      let doc = Document(try await fetch("api/" + type, query.merging(page) { _, current in current }))
      rows += doc.raw.list("data").map(AdminRow.init)
      page = doc.nextPage ?? [:]
      if doc.more && page.isEmpty { throw TeaError("无法读取下一页，已停止以免覆盖未加载的条目") }
    } while !page.isEmpty
    return rows
  }
  func adminSave(_ type: String, id: String? = nil, fields: JSON, relationships: JSON = [:]) async throws {
    if let id { _ = try await patch(type, id, fields, relationships: relationships) }
    else {
      var row: JSON = ["type": type, "attributes": fields]
      if !relationships.isEmpty { row["relationships"] = relationships }
      _ = try await fetch("api/" + type, body: ["data": row])
    }
  }
}

struct AdminOrderButtons: View {
  let name: String
  let index: Int
  let count: Int
  let move: (Int) -> Void
  var body: some View {
    Button { move(-1) } label: { Image(systemName: "chevron.up") }.disabled(index == 0)
      .accessibilityLabel("上移\(name)").buttonStyle(.borderless)
    Button { move(1) } label: { Image(systemName: "chevron.down") }.disabled(index + 1 == count)
      .accessibilityLabel("下移\(name)").buttonStyle(.borderless)
  }
}

struct AdminGroups: View {
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var rows: [AdminRow] = []
  var body: some View {
    Form {
      Section("用户组") {
        NavigationLink("创建用户组") { AdminGroupEditor(row: nil, saved: refresh) }
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
          HStack {
            NavigationLink(row.data.string("namePlural")) { AdminGroupEditor(row: row, saved: refresh) }
            Spacer()
            AdminOrderButtons(name: row.data.string("namePlural"), index: index, count: rows.count) { offset in
              let previous = rows.map(\.id)
              var order = previous
              order.swapAt(index, index + offset)
              operation.run {
                let fresh = try await fetch()
                guard fresh.map(\.id) == previous else { rows = fresh; throw TeaError("用户组顺序已变更，请重新排序") }
                _ = try await account.client.fetch("api/groups/order", body: ["order": order])
                try await refresh()
              }
            }
          }
        }
      }
    }.inputForm().navigationTitle("用户组").working(operation)
      .onAppear { if rows.isEmpty { operation.run { try await refresh() } } }
      .refreshable { operation.run { try await refresh() } }
  }
  private func fetch() async throws -> [AdminRow] {
    try await account.client.adminRows("groups").sorted { ($0.data["position"] as? Int ?? Int.max) < ($1.data["position"] as? Int ?? Int.max) }
  }
  private func refresh() async throws { rows = try await fetch() }
}

private struct AdminGroupEditor: View {
  let row: AdminRow?
  let saved: () async throws -> Void
  @EnvironmentObject private var account: Account
  @Environment(\.dismiss) private var dismiss
  @StateObject private var operation = OperationState()
  @State private var singular = ""
  @State private var plural = ""
  @State private var color = ""
  @State private var icon = ""
  @State private var hidden = false
  @State private var confirm = false
  var body: some View {
    Form {
      TextField("单数名称", text: $singular)
      TextField("复数名称", text: $plural)
      TextField("颜色（例如 #795548）", text: $color)
      TextField("图标类名", text: $icon)
      Toggle("隐藏用户组", isOn: $hidden).disabled(row?.id == "1")
      Button("保存用户组") {
        operation.run {
          var attrs: JSON = ["nameSingular": singular, "namePlural": plural,
            "color": color.isEmpty ? NSNull() as Any : color, "icon": icon.isEmpty ? NSNull() as Any : icon]
          if row?.id != "1" { attrs["isHidden"] = hidden }
          try await account.client.adminSave("groups", id: row?.id, fields: attrs)
          try await saved(); dismiss()
        }
      }.disabled(singular.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || plural.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      if let row, !["1", "2", "3"].contains(row.id) {
        Button("删除用户组", role: .destructive) { confirm = true }
      }
    }.inputForm().navigationTitle(row == nil ? "创建用户组" : "编辑用户组").working(operation)
      .onAppear {
        guard let a = row?.data else { return }
        singular = a.string("nameSingular"); plural = a.string("namePlural")
        color = a.string("color"); icon = a.string("icon"); hidden = a.flag("isHidden")
      }.confirmationDialog("删除此用户组？", isPresented: $confirm, titleVisibility: .visible) {
        if let row { Button("删除用户组", role: .destructive) {
          operation.run { _ = try await account.client.fetch("api/groups/" + row.id, method: "DELETE"); try await saved(); dismiss() }
        } }
      }
  }
}

private struct TagPosition: Equatable {
  let id: String
  var children: [String]
}

struct AdminTags: View {
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var rows: [AdminRow] = []
  @State private var original: [TagPosition] = []
  @State private var order: [TagPosition] = []
  private var secondaries: [AdminRow] { rows.filter { row in !order.contains { $0.id == row.id || $0.children.contains(row.id) } } }
  var body: some View {
    Form {
      Section {
        NavigationLink("创建标签") { AdminTagEditor(row: nil, saved: refresh) }.disabled(order != original)
        NavigationLink("发帖标签数量") {
          AdminSettingsForm(title: "发帖标签数量", fields: [
            .init("flarum-tags.min_primary_tags", "最少主标签"), .init("flarum-tags.max_primary_tags", "最多主标签"),
            .init("flarum-tags.min_secondary_tags", "最少次标签"), .init("flarum-tags.max_secondary_tags", "最多次标签")
          ], extensionID: "flarum-tags")
        }
      }
      ForEach(Array(order.enumerated()), id: \.element.id) { index, parent in
        Section {
          HStack {
            tagLink(parent.id)
            Menu("层级") {
              Button("设为次标签") { order.remove(at: index) }
              ForEach(order.filter { $0.id != parent.id }, id: \.id) { target in
                Button("移入\(name(target.id))") {
                  order.removeAll { $0.id == parent.id }
                  if let t = order.firstIndex(where: { $0.id == target.id }) { order[t].children.append(parent.id) }
                }
              }
            }.disabled(!parent.children.isEmpty)
            AdminOrderButtons(name: name(parent.id), index: index, count: order.count) { order.swapAt(index, index + $0) }
          }
          ForEach(Array(parent.children.enumerated()), id: \.element) { childIndex, child in
            HStack {
              tagLink(child).padding(.leading, 12)
              Menu("层级") {
                Button("设为主标签") { order[index].children.removeAll { $0 == child }; order.append(TagPosition(id: child, children: [])) }
                Button("设为次标签") { order[index].children.removeAll { $0 == child } }
                ForEach(order.filter { $0.id != parent.id }, id: \.id) { target in
                  Button("移入\(name(target.id))") {
                    order[index].children.removeAll { $0 == child }
                    if let t = order.firstIndex(where: { $0.id == target.id }) { order[t].children.append(child) }
                  }
                }
              }
              AdminOrderButtons(name: name(child), index: childIndex, count: parent.children.count) {
                order[index].children.swapAt(childIndex, childIndex + $0)
              }
            }
          }
        } header: { if index == 0 { Text("主标签") } }
      }
      Section("次标签") {
        ForEach(secondaries) { row in
          HStack {
            tagLink(row.id)
            Menu("层级") {
              Button("设为主标签") { order.append(TagPosition(id: row.id, children: [])) }
              ForEach(order, id: \.id) { target in
                Button("移入\(name(target.id))") {
                  if let t = order.firstIndex(where: { $0.id == target.id }) { order[t].children.append(row.id) }
                }
              }
            }
          }
        }
      }
      if order != original {
        Button("保存标签层级与顺序") { operation.run { try await saveOrder() } }
        Button("撤销未保存的排序") { order = original }
      }
    }.inputForm().navigationTitle("板块与标签").working(operation)
      .onAppear { if rows.isEmpty { operation.run { try await refresh() } } }
      .refreshable { if order == original { operation.run { try await refresh() } } }
  }
  private func name(_ id: String) -> String { rows.first { $0.id == id }?.data.string("name") ?? id }
  private func tagLink(_ id: String) -> some View {
    NavigationLink(name(id)) { AdminTagEditor(row: rows.first { $0.id == id }, saved: refresh) }.disabled(order != original)
  }
  private func layout(_ source: [AdminRow]) -> [TagPosition] {
    let ordered = source.filter { $0.data.flag("isPrimary") }.sorted { ($0.data["position"] as? Int ?? Int.max) < ($1.data["position"] as? Int ?? Int.max) }
    return ordered.filter { $0.raw.relation("parent").obj("data").string("id").isEmpty }.map { parent in
      TagPosition(id: parent.id, children: ordered.filter { $0.raw.relation("parent").obj("data").string("id") == parent.id }.map(\.id))
    }
  }
  private func refresh() async throws {
    rows = try await account.client.adminRows("tags", query: ["include": "parent"])
    original = layout(rows); order = original
  }
  private func saveOrder() async throws {
    let fresh = try await account.client.adminRows("tags", query: ["include": "parent"])
    guard layout(fresh) == original, Set(fresh.map(\.id)) == Set(rows.map(\.id)) else {
      throw TeaError("服务器上的标签已变更。请撤销本次排序并刷新")
    }
    let expected = Set(fresh.filter { $0.data.flag("isPrimary") }.map(\.id))
    guard expected == Set(original.flatMap { [$0.id] + $0.children }) else { throw TeaError("现有标签层级异常，无法安全保存排序") }
    _ = try await account.client.fetch("api/tags/order", body: ["order": order.map { ["id": $0.id, "children": $0.children] as JSON }])
    try await refresh()
  }
}

private struct AdminTagEditor: View {
  let row: AdminRow?
  let saved: () async throws -> Void
  @EnvironmentObject private var account: Account
  @Environment(\.dismiss) private var dismiss
  @StateObject private var operation = OperationState()
  @State private var name = ""
  @State private var slug = ""
  @State private var description = ""
  @State private var color = ""
  @State private var icon = ""
  @State private var sort = ""
  @State private var hidden = false
  @State private var restricted = false
  @State private var confirm = false
  var body: some View {
    Form {
      TextField("名称", text: $name); TextField("链接别名", text: $slug)
      TextField("说明", text: $description, axis: .vertical).lineLimit(2...8)
      TextField("颜色", text: $color); TextField("图标类名", text: $icon)
      AdminValueField(field: .init("sort", "默认排序", .labels(["": "使用站点默认", "latest": "最新回复", "top": "最多回复", "newest": "最新创建", "oldest": "最早创建"])), value: $sort)
      Toggle("在总讨论列表中隐藏", isOn: $hidden)
      if row != nil { Toggle("为此标签单独设置权限", isOn: $restricted) }
      Button("保存标签") { operation.run {
        var attrs: JSON = ["name": name, "slug": slug, "description": description,
          "color": color.isEmpty ? NSNull() as Any : color, "icon": icon.isEmpty ? NSNull() as Any : icon,
          "defaultSort": sort.isEmpty ? NSNull() as Any : sort, "isHidden": hidden]
        if row != nil { attrs["isRestricted"] = restricted }
        try await account.client.adminSave("tags", id: row?.id, fields: attrs)
        try await saved(); dismiss()
      } }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || slug.isEmpty)
      if let row {
        if account.permissions.flag("canConfigureSeo") {
          NavigationLink("页面元数据") { NativeSEOMetadata(resourceID: "tags-" + row.id) }
        }
        Button("删除标签", role: .destructive) { confirm = true }
      }
    }.inputForm().navigationTitle(row == nil ? "创建标签" : "编辑标签").working(operation)
      .onAppear {
        guard let a = row?.data else { return }
        name = a.string("name"); slug = a.string("storedSlug").isEmpty ? a.string("slug") : a.string("storedSlug")
        description = a.string("description"); color = a.string("color"); icon = a.string("icon")
        sort = a.string("defaultSort"); hidden = a.flag("isHidden"); restricted = a.flag("isRestricted")
      }.confirmationDialog("删除此标签？", isPresented: $confirm, titleVisibility: .visible) {
        if let row { Button("删除标签", role: .destructive) {
          operation.run { _ = try await account.client.fetch("api/tags/" + row.id, method: "DELETE"); try await saved(); dismiss() }
        } }
      }
  }
}

struct AdminPermissions: View {
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  @StateObject private var operation = OperationState()
  @State private var groups: [AdminRow] = []
  @State private var tags: [AdminRow] = []
  @State private var scope = ""
  private var grants: [String: [String]] { store.snapshot?.grants ?? [:] }
  private var prefix: String { scope.isEmpty ? "" : "tag" + scope + "." }
  private var rows: [String] {
    let existing = grants.keys.compactMap { key -> String? in
      if prefix.isEmpty { return key.range(of: #"^tag\d+\."#, options: .regularExpression) == nil ? key : nil }
      return key.hasPrefix(prefix) ? String(key.dropFirst(prefix.count)) : nil
    }
    let declared = AdminPermissionNames.all.filter { prefix.isEmpty || $0.hasPrefix("discussion.") || ["viewForum", "startDiscussion"].contains($0) }
    let mime = store.snapshot?.settings.string("fof-upload.mimeTypes") ?? ""
    let types = (try? JSONSerialization.jsonObject(with: Data(mime.utf8))) as? JSON ?? [:]
    let upload = prefix.isEmpty ? types.values.compactMap { rule -> String? in
      guard let slug = (rule as? JSON)?["permission_slug"] as? String, !slug.isEmpty else { return nil }
      return "fof-upload.upload-mime." + slug
    } : []
    return Set(existing + declared + upload).sorted()
  }
  var body: some View {
    List {
      if !tags.isEmpty {
        Picker("权限范围", selection: $scope) {
          Text("整个茶馆").tag("")
          ForEach(tags) { row in Text(row.data.string("name")).tag(row.id) }
        }
      }
      if scope.isEmpty {
        NavigationLink("作者操作时限") {
          let options: [String: String] = ["-1": "不限时", "10": "10 分钟", "reply": "有人回复前", "0": "不允许"]
          AdminSettingsForm(title: "作者操作时限", fields: [.init("allow_renaming", "给自己的讨论改名", .labels(options)),
            .init("allow_post_editing", "编辑自己的帖子", .labels(options)), .init("allow_hide_own_posts", "隐藏自己的帖子", .labels(options))])
        }
      }
      ForEach(rows, id: \.self) { key in
        NavigationLink {
          AdminPermissionEditor(key: prefix + key, title: AdminPermissionNames.title(key), groups: groups)
            .id(prefix + key)
        } label: {
          VStack(alignment: .leading, spacing: 4) {
            Text(AdminPermissionNames.title(key))
            Text((grants[prefix + key] ?? []).map { id in groups.first { $0.id == id }?.data.string("namePlural") ?? id }.joined(separator: "、"))
              .font(.caption).foregroundStyle(.secondary)
          }
        }.disabled(groups.isEmpty)
      }
    }.navigationTitle("权限").working(operation).onAppear {
      if groups.isEmpty { operation.run { try await refresh() } }
    }.refreshable { operation.run { try await refresh(); try await store.reload(account) } }
  }
  private func refresh() async throws {
    groups = try await account.client.adminRows("groups")
    if store.snapshot?.enabled.contains("flarum-tags") == true {
      tags = try await account.client.adminRows("tags").filter { $0.data.flag("isRestricted") }
    }
  }
}

private struct AdminPermissionEditor: View {
  let key: String
  let title: String
  let groups: [AdminRow]
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  @StateObject private var operation = OperationState()
  @State private var selected = Set<String>()
  @State private var original = Set<String>()
  @State private var confirm = false
  var body: some View {
    Form {
      Section("\(title)") {
        Text(key).font(.caption).textSelection(.enabled)
        ForEach(groups.filter { $0.id != "1" && ($0.id != "2" || original.contains("2") || key.hasSuffix("viewForum") || key == "searchUsers") }) { group in
          Toggle(group.data.string("namePlural"), isOn: Binding(get: { selected.contains(group.id) }, set: { enabled in
            if enabled { selected.insert(group.id) } else { selected.remove(group.id) }
          }))
        }
      }
      Button("保存权限") { confirm = true }.disabled(selected == original)
    }.inputForm().navigationTitle(title).working(operation).onAppear(perform: reload)
      .confirmationDialog("应用此权限变更？", isPresented: $confirm, titleVisibility: .visible) {
        Button("保存权限") { operation.run {
          try await store.reload(account)
          guard Set(store.snapshot?.grants[key] ?? []) == original else { reload(); throw TeaError("此权限已被修改，请重新选择用户组") }
          _ = try await account.client.fetch("api/permission", body: ["permission": key, "groupIds": selected.sorted()])
          try await store.reload(account); reload()
        } }
      }
  }
  private func reload() { original = Set(store.snapshot?.grants[key] ?? []); selected = original }
}

enum AdminPermissionNames {
  static let all = """
viewForum viewHiddenGroups searchUsers user.viewLastSeenAt startDiscussion createAccessToken user.editAvatar discussion.reply discussion.viewIpsPosts discussion.rename discussion.hide discussion.delete postWithoutThrottle discussion.editPosts discussion.hidePosts discussion.deletePosts user.editCredentials user.editGroups user.edit moderateAccessTokens discussion.viewFlags discussion.flagPosts discussion.startWithoutApproval discussion.replyWithoutApproval discussion.approvePosts mentionGroups flarum-audit.view flarum-audit.viewLimited dialog.sendMessage dialog.messageUsersWithoutPermission dialog.sendMessageWithoutThrottle dialog.viewIps discussion.flarum-realtime.view-who-types flarum-realtime.view-all-typing discussion.tag bypassTagCounts discussion.sticky discussion.lock user.suspend discussion.likePosts discussion.votePosts discussion.canSeeVotes discussion.canSeeVoters fof.gamification.viewRankingPage discussion.upvote_notifications discussion.downvote_notifications discussion.polls.viewResultsWithoutVoting discussion.polls.start startGlobalPoll polls.selfEdit polls.selfPostEdit uploadPollImages discussion.polls.vote polls.changeVote discussion.polls.moderate viewPollGroups startPollGroup polls.moderate_group badges.moderate badges.giveManually badges.viewList badges.viewUserBadges fof-seo.canConfigure fof-upload.upload fof-upload.download fof-upload.viewUserUploads fof-upload.deleteUserUploads fof-upload.deleteOwnUploads fof-upload.upload-shared-files fof-upload.access-shared-files fof.user-directory.view
""".split(whereSeparator: \.isWhitespace).map(String.init)
  static func title(_ key: String) -> String {
    ["viewForum": "查看茶馆", "searchUsers": "搜索茶友", "viewHiddenGroups": "查看隐藏用户组", "startDiscussion": "发起讨论", "discussion.reply": "回复讨论", "discussion.rename": "修改讨论标题", "discussion.hide": "隐藏讨论", "discussion.delete": "永久删除讨论", "discussion.editPosts": "编辑帖子", "discussion.hidePosts": "隐藏帖子", "discussion.deletePosts": "永久删除帖子", "discussion.viewFlags": "查看举报", "discussion.flagPosts": "举报帖子", "discussion.approvePosts": "审核帖子", "discussion.sticky": "置顶讨论", "discussion.lock": "锁定讨论", "discussion.tag": "更改标签", "user.suspend": "封禁茶友", "user.editGroups": "修改茶友用户组", "user.editCredentials": "修改茶友凭据"][key] ?? key
  }
}
