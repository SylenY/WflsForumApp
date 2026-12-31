import SwiftUI
import UniformTypeIdentifiers

struct MemberManagement: View {
  let id: String
  var changed: (JSON) -> Void
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var user: JSON = [:]
  @State private var groups: [JSON] = []
  @State private var memberships: Set<String> = []
  @State private var username = ""
  @State private var email = ""
  @State private var password = ""
  @State private var reason = ""
  @State private var message = ""
  @State private var suspension = 0
  @State private var until = Date().addingTimeInterval(86400)
  @State private var importing = false
  @State private var pending: String?
  @State private var confirm = false
  @State private var removed = false
  private var a: JSON { user.attrs }
  private var selfEdit: Bool { account.member?.id == id }
  private var restricted: Bool { !memberships.isDisjoint(with: ["1"]) && account.member?.admin != true }
  private var hasParentLink: Bool { !a.isEmpty && !removed }

  var body: some View {
    Form {
      if removed { ContentUnavailableView("账号已删除", systemImage: "person.crop.circle.badge.minus") }
      else if hasParentLink {
        credentials
        membershipsForm
        avatarForm
        suspensionForm
        if a.flag("canDelete") { Section { Button("删除账号", role: .destructive) { ask("delete") } } }
      } else { Button("读取账号资料") { operation.run { try await load() } } }
    }.inputForm().navigationTitle("管理茶友")
      .task { operation.run { try await load() } }
      .working(operation)
      .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
        operation.run { _ = try await account.client.upload(try result.get(), avatarFor: id); try await load() }
      }
      .confirmationDialog("确认执行这项账号操作？", isPresented: $confirm, titleVisibility: .visible) {
        Button(pending == "delete" ? "删除账号" : "确认", role: pending == "delete" || pending == "avatar" ? .destructive : nil) {
          if let pending { operation.run { try await apply(pending) } }
        }
      }
  }
  private func ask(_ action: String) { pending = action; confirm = true }
  @ViewBuilder private var credentials: some View {
    if a.flag("canEditCredentials") && !restricted {
      Section("账号资料") {
        TextField("用户名", text: $username).autocorrectionDisabled()
        if !selfEdit {
          TextField("邮箱", text: $email).autocorrectionDisabled()
          SecureField("新密码（留空时保留原密码）", text: $password)
          if account.member?.admin == true && !a.flag("isEmailConfirmed") {
            Button("激活邮箱") { ask("activate") }
          }
        }
        Button("保存账号资料") { ask("credentials") }.disabled(username.clean.isEmpty || (!selfEdit && email.clean.isEmpty))
      }
    }
  }
  @ViewBuilder private var membershipsForm: some View {
    if a.flag("canEditGroups") {
      Section("用户组") {
        ForEach(groups, id: \.identifier) { group in
          let key = group.identifier
          Toggle(group.attrs.string("nameSingular"), isOn: Binding(get: { memberships.contains(key) }, set: { enabled in
            if enabled { memberships.insert(key) } else { memberships.remove(key) }
          })).disabled(key == "1" && (selfEdit || account.member?.admin != true))
        }
        Button("保存用户组") { ask("groups") }
      }
    }
  }
  @ViewBuilder private var avatarForm: some View {
    if a.flag("canEditAvatar") {
      Section("头像") {
        Button("选取新头像") { importing = true }
        if !a.string("avatarUrl").isEmpty { Button("移除头像", role: .destructive) { ask("avatar") } }
      }
    }
  }
  @ViewBuilder private var suspensionForm: some View {
    if a.flag("canSuspend") {
      Section("封禁") {
        Picker("封禁期限", selection: $suspension) {
          Text("无封禁").tag(0); Text("限时封禁").tag(1); Text("永久封禁").tag(2)
        }
        if suspension == 1 { DatePicker("解封时间", selection: $until, in: Date()...) }
        if suspension != 0 {
          TextField("内部原因", text: $reason, axis: .vertical)
          TextField("向茶友显示的说明", text: $message, axis: .vertical)
        }
        Button("保存封禁状态") { ask("suspension") }.disabled(suspension == 1 && until <= Date())
      }
    }
  }
  private func load() async throws {
    let row = try await account.client.fetch("api/users/" + id, ["include": "groups"]).obj("data")
    if row.attrs.flag("canEditGroups") {
      groups = try await account.client.fetch("api/groups").list("data").filter { !["2", "3"].contains($0.identifier) }
    }
    user = row
    memberships = Set(row.relation("groups").list("data").map(\.identifier))
    username = a.string("username"); email = a.string("email"); password = ""
    reason = a.string("suspendReason"); message = a.string("suspendMessage")
    let expiry = a.string("suspendedUntil").isoDate
    suspension = expiry.map { $0 > Date() ? ($0.formatted(.iso8601).hasPrefix("2038-01-01") ? 2 : 1) : 0 } ?? 0
    until = suspension == 1 ? expiry ?? Date() : Date().addingTimeInterval(86400)
    changed(row)
  }
  private func apply(_ action: String) async throws {
    switch action {
    case "delete":
      _ = try await account.client.fetch("api/users/" + id, method: "DELETE"); removed = true; changed([:]); return
    case "avatar":
      _ = try await account.client.fetch("api/users/" + id + "/avatar", method: "DELETE")
    case "activate":
      try await account.client.patch("users", id, ["isEmailConfirmed": true])
    case "credentials":
      var fields: JSON = [:]
      if username.clean != a.string("username") { fields["username"] = username.clean }
      if !selfEdit {
        if email.clean != a.string("email") { fields["email"] = email.clean }
        if !password.isEmpty { fields["password"] = password }
      }
      if !fields.isEmpty { try await account.client.patch("users", id, fields) }
    case "groups":
      let rows = memberships.sorted().map { ["type": "groups", "id": $0] }
      try await account.client.patch("users", id, [:], relationships: ["groups": ["data": rows]])
    case "suspension":
      let expiry: Any = suspension == 0 ? NSNull() : (suspension == 2 ? "2038-01-01T00:00:00Z" : until.formatted(.iso8601))
      try await account.client.patch("users", id, ["suspendedUntil": expiry, "suspendReason": reason, "suspendMessage": message])
    default: return
    }
    try await load()
    if selfEdit { await account.refresh() }
  }
}

struct CreateForumMember: View {
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var name = ""
  @State private var email = ""
  @State private var password = ""
  @State private var requireConfirmation = true
  @State private var created: Member?
  var body: some View {
    Form {
      Section("新账号") {
        TextField("用户名", text: $name).autocorrectionDisabled()
        TextField("邮箱", text: $email).autocorrectionDisabled()
        SecureField("初始密码", text: $password)
        Toggle("要求验证邮箱", isOn: $requireConfirmation)
        Button("创建账号") {
          operation.run {
            let response = try await account.client.fetch("api/users", body: ["data": ["type": "users", "attributes": [
              "username": name.clean, "email": email.clean, "password": password, "isEmailConfirmed": !requireConfirmation,
            ]]])
            created = Member(response.obj("data")); name = ""; email = ""; password = ""
          }
        }.disabled(name.clean.isEmpty || email.clean.isEmpty || password.isEmpty)
      }
      if let created { NavigationLink("查看新账号 \(created.name)") { PublicMember(member: created) } }
    }.inputForm().navigationTitle("创建茶友账号").working(operation)
  }
}
