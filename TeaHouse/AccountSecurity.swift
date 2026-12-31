import SwiftUI

struct AccountSecurity: View {
  let member: Member
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var email = ""
  @State private var replacement = ""
  @State private var password = ""
  @State private var preferences: [String: Bool] = [:]
  @State private var original: [String: Bool] = [:]
  @State private var loaded = false
  @State private var notice: String?
  var body: some View {
    Form {
      Section("邮箱") {
        if !email.isEmpty { LabeledContent("当前邮箱", value: email) }
        TextField("新邮箱", text: $replacement).textContentType(.emailAddress)
        SecureField("当前密码", text: $password)
        Button("提交邮箱变更") {
          operation.run {
            defer { password = "" }
            _ = try await account.client.fetch("api/users/" + member.id, body: [
              "data": ["type": "users", "id": member.id, "attributes": ["email": replacement.clean]],
              "meta": ["password": password],
            ], method: "PATCH")
            replacement = ""
            notice = "请检查新邮箱并完成确认。"
          }
        }.disabled(replacement.clean.isEmpty || password.isEmpty)
        Button("发送密码重置邮件") {
          operation.run {
            try await account.client.requestPasswordReset(email)
            notice = "如果邮箱可以接收重置邮件，请按邮件提示操作。"
          }
        }.disabled(email.isEmpty)
      }
      EmailLinkEntry()
      if loaded && !preferences.isEmpty {
        Section("通知偏好") {
          ForEach(preferences.keys.sorted(), id: \.self) { key in
            Toggle(notificationName(key), isOn: Binding(get: { preferences[key] ?? false }, set: { preferences[key] = $0 }))
          }
          Button("保存通知偏好") {
            operation.run {
              let changes = preferences.filter { original[$0.key] != $0.value }
              try await account.client.patch("users", member.id, ["preferences": changes])
              original = preferences
            }
          }.disabled(preferences == original)
          Button("恢复默认通知偏好") {
            operation.run {
              _ = try await account.client.fetch("api/users/" + member.id + "/notification-preferences", method: "DELETE")
              try await load()
            }
          }
        }
      }
      if let notice { Text(notice).foregroundStyle(.secondary) }
      if !loaded { Button("读取账号设置") { operation.run { try await load() } } }
    }.navigationTitle("账号安全").inputForm().working(operation)
      .onAppear { if !loaded { operation.run { try await load() } } }
  }
  private func load() async throws {
    let profile = try await account.client.fetch("api/users/" + member.id).obj("data").attrs
    email = profile.string("email")
    preferences = profile.obj("preferences").reduce(into: [:]) { result, setting in
      if setting.key.hasPrefix("notify_"), let value = setting.value as? Bool { result[setting.key] = value }
    }
    original = preferences
    loaded = true
  }
  private func notificationName(_ key: String) -> String {
    let parts = key.split(separator: "_")
    guard parts.count == 3 else { return key }
    let kinds = ["discussionRenamed": "主题改名", "newPost": "关注的主题有新回复", "postLiked": "帖子收到点赞", "postMentioned": "帖子被引用", "userMentioned": "被提及", "newPrivateMessage": "收到私信", "groupMentioned": "群组被提及", "badgeEarned": "获得徽章"]
    let channels = ["alert": "应用内", "email": "邮件", "webpush": "网页推送"]
    return (kinds[String(parts[1])] ?? String(parts[1])) + " · " + (channels[String(parts[2])] ?? String(parts[2]))
  }
}

struct EmailLinkEntry: View {
  @State private var value = ""
  @State private var action: LinkedDestination?
  var body: some View {
    Section("邮件链接") {
      TextField("粘贴茶馆验证或重置链接", text: $value)
        .textContentType(.URL)
      Button("处理链接") {
        if let url = validURL { action = LinkedDestination(url: url); value = "" }
      }.disabled(validURL == nil)
    }.sheet(item: $action) { NativeDestination(destination: $0) }
  }
  private var validURL: URL? {
    guard let url = URL(string: value.clean) else { return nil }
    switch NativeRoute(url) {
    case .confirm, .reset: return url
    default: return nil
    }
  }
}

struct EmailAction: View {
  let token: String, reset: Bool
  @EnvironmentObject private var account: Account
  @Environment(\.dismiss) private var dismiss
  @StateObject private var operation = OperationState()
  @State private var password = ""
  @State private var repeated = ""
  var body: some View {
    Form {
      if reset {
        SecureField("新密码", text: $password).textContentType(.newPassword)
        SecureField("再次输入密码", text: $repeated).textContentType(.newPassword)
      } else {
        Text("确认此邮箱后，应用会登录到该链接对应的茶馆账号。")
      }
      Button(reset ? "重置密码并登录" : "确认邮箱并登录") {
        operation.run {
          try await account.completeEmailAction(token, password: reset ? password : nil)
          dismiss()
        }
      }.disabled(reset && (password.count < 8 || password != repeated))
    }.navigationTitle(reset ? "重置密码" : "确认邮箱").inputForm().working(operation)
  }
}
