import SwiftUI

struct MemberBadges: View {
  let member: Member
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var revision = 0
  @State private var revoke: PageRow?
  private var owner: Bool { account.member?.id == member.id }
  private var moderator: Bool { account.permissions.flag("canModerateBadges") }
  var body: some View {
    Pages(path: "user-badges", params: ["filter[user]": member.id, "include": "badge,badge.category", "sort": "-earnedAt"], empty: "暂无徽章", revision: revision) { row in
      let ref = row.data.relation("badge").obj("data")
      if let resource = row.document.resource(ref) {
        HStack {
          NavigationLink {
            BadgeRecipients(badge: PageRow(data: resource, document: row.document))
          } label: {
            VStack(alignment: .leading, spacing: 4) {
              BadgeLabel(attributes: resource.attrs)
              if row.a.flag("isPrimary") { Label("精选徽章", systemImage: "star.fill").font(.caption) }
              if !row.a.string("reason").isEmpty { Text(row.a.string("reason")).font(.caption).foregroundStyle(.secondary) }
            }
          }
          if owner || (moderator && row.a.string("grantedBy") == "manual") {
            Menu {
              if owner {
                Button(row.a.flag("isPrimary") ? "取消精选" : "设为精选") { toggle(row, "toggleFavorite") }
                if !row.a.flag("isPrimary") {
                  Button(row.a.flag("showOnCard") ? "从资料卡隐藏" : "显示在资料卡") { toggle(row, "toggleVisibility") }
                }
              }
              if moderator && row.a.string("grantedBy") == "manual" {
                Button("撤销徽章", role: .destructive) { revoke = row }
              }
            } label: { Label("徽章操作", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
              .buttonStyle(.borderless)
          }
        }
      }
    }.navigationTitle("\(member.name)的徽章")
      .toolbar {
        if moderator || account.permissions.flag("canGiveBadges") {
          ToolbarItem {
            NavigationLink {
              MemberBadgeActions(member: member, moderator: moderator) { revision += 1 }
            } label: { Label("管理徽章", systemImage: "medal") }
          }
        }
      }
      .confirmationDialog("撤销这枚徽章？", isPresented: Binding(get: { revoke != nil }, set: { if !$0 { revoke = nil } }), titleVisibility: .visible) {
        if let row = revoke { Button("撤销徽章", role: .destructive) { operation.run {
          _ = try await account.client.fetch("api/user-badges/" + row.id, method: "DELETE")
          revision += 1
        } } }
      }.working(operation)
  }
  private func toggle(_ row: PageRow, _ action: String) {
    operation.run {
      _ = try await account.client.fetch("api/user-badges/" + row.id + "/toggle", body: ["action": action])
      revision += 1
    }
  }
}

private struct MemberBadgeActions: View {
  let member: Member
  let moderator: Bool
  let changed: () -> Void
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var all = [AdminRow]()
  @State private var assigned = Set<String>()
  @State private var grant = ""
  @State private var recalculate = ""
  @State private var reason = ""
  @State private var noRevoke = true
  @State private var reapplyActions = false
  @State private var confirmation = false
  @State private var status = ""
  private var manual: [AdminRow] { all.filter { $0.data.obj("triggerConfig").list("conditions").isEmpty && !assigned.contains($0.id) } }
  var body: some View {
    Form {
      Section("授予徽章") {
        Picker("徽章", selection: $grant) {
          Text("选择徽章").tag("")
          ForEach(manual) { Text($0.data.string("name")).tag($0.id) }
        }
        TextField("授予原因（选填）", text: $reason, axis: .vertical).lineLimit(2...6)
        Button("授予") { operation.run {
          let selected = grant
          try await account.client.adminSave("user-badges", fields: ["userId": member.id, "badgeId": selected, "reason": reason.clean])
          grant = ""; reason = ""; assigned.insert(selected); status = "已授予徽章"; changed()
        } }.disabled(grant.isEmpty)
      }
      if moderator {
        Section("重新计算") {
          Picker("范围", selection: $recalculate) {
            Text("全部徽章").tag("")
            ForEach(all) { Text($0.data.string("name")).tag($0.id) }
          }
          Toggle("保留已授予徽章", isOn: $noRevoke)
          Toggle("重新应用徽章奖励", isOn: $reapplyActions)
          Button("重新计算") { confirmation = true }
        }
      }
      if !status.isEmpty { Text(status).foregroundStyle(.secondary) }
    }.inputForm().navigationTitle("管理\(member.name)的徽章")
      .working(operation).onAppear { if all.isEmpty { operation.run { try await load() } } }
      .confirmationDialog("根据最新条件重新计算这位茶友的徽章？", isPresented: $confirmation, titleVisibility: .visible) {
        Button("重新计算") { operation.run {
          var body: JSON = ["userId": member.id, "noRevoke": noRevoke, "reapplyActions": reapplyActions]
          if !recalculate.isEmpty { body["badgeId"] = recalculate }
          let result = try await account.client.fetch("api/badges/recalculate", body: body)
          status = "已重新计算徽章。新增 \(result.string("awarded"))，撤销 \(result.string("revoked"))。"
          changed()
          try await load()
        } }
      }
  }
  private func load() async throws {
    async let catalog = account.client.adminRows("badges", query: ["include": "category"])
    async let earned = account.client.adminRows("user-badges", query: ["filter[user]": member.id, "include": "badge"])
    let (badges, records) = try await (catalog, earned)
    all = badges.filter { $0.data.flag("isActive") }
    assigned = Set(records.map { $0.raw.relation("badge").obj("data").identifier })
  }
}
