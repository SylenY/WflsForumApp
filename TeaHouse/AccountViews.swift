import SwiftUI
import UniformTypeIdentifiers

@MainActor final class OperationState: ObservableObject {
  @Published var busy = false
  @Published var error = ""
  func run(_ operation: @escaping @MainActor () async throws -> Void) {
    guard !busy else { return }
    error = ""
    busy = true
    Task {
      defer { busy = false }
      do { try await operation() } catch { self.error = error.localizedDescription }
    }
  }
}
struct Working: ViewModifier {
  @ObservedObject var state: OperationState
  func body(content: Content) -> some View {
    content.disabled(state.busy).overlay {
      if state.busy {
        ProgressView().padding().background(
          .regularMaterial, in: RoundedRectangle(cornerRadius: 14))
      }
    }
    .alert(
      "未能完成操作",
      isPresented: Binding(get: { !state.error.isEmpty }, set: { if !$0 { state.error = "" } })
    ) {
      Button("好", role: .cancel) {}
    } message: {
      Text(state.error)
    }
  }
}
extension View {
  func working(_ state: OperationState) -> some View { modifier(Working(state: state)) }
  func inputForm() -> some View {
    formStyle(.grouped).scrollDismissesKeyboard(.interactively)
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            HideKeyboard {
              UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
          }
        }
      #endif
  }
}
struct Enrollment: View {
  let register: Bool
  @EnvironmentObject var account: Account
  @Environment(\.dismiss) var dismiss
  @StateObject private var op = OperationState()
  @State private var username = ""
  @State private var email = ""
  @State private var password = ""
  @State private var repeatPassword = ""
  @State private var sent = false
  var body: some View {
    Form {
      if sent {
        Section {
          Text("如果邮箱关联了茶馆账号，你会收到一封重置密码邮件。请按邮件提示完成重置。")
          Button("返回登录") { dismiss() }
        }
      } else {
        Section {
          if register { TextField("用户名", text: $username).textContentType(.username) }
          TextField("邮箱", text: $email).textContentType(.emailAddress)
            #if os(iOS)
              .keyboardType(.emailAddress)
            #endif
          if register {
            SecureField("密码", text: $password).textContentType(.newPassword)
            SecureField("再次输入密码", text: $repeatPassword).textContentType(.newPassword)
            if !repeatPassword.isEmpty && password != repeatPassword {
              Text("两次密码不一致").foregroundStyle(.red)
            }
          }
        }.autocorrectionDisabled()
          #if os(iOS)
            .textInputAutocapitalization(.never)
          #endif
        Section {
          Button(register ? "注册并登录" : "发送重置邮件") {
            op.run {
              if register {
                try await account.login(username.clean, password, email: email.clean)
              } else {
                _ = try await account.client.fetch("api/forgot", body: ["email": email.clean])
                sent = true
              }
            }
          }.disabled(
            !email.clean.contains("@")
              || (register
                && (username.clean.isEmpty || password.isEmpty || repeatPassword != password))
          )
        } footer: {
          if register { Text("注册后请检查邮箱，按邮件提示激活账号。") }
        }
      }
    }.inputForm().navigationTitle(register ? "注册茶馆账号" : "找回密码").working(op)
      .interactiveDismissDisabled(op.busy).navigationBarBackButtonHidden(op.busy)
  }
}
struct ProfileActions: View {
  let me: Member
  @EnvironmentObject var account: Account
  var body: some View {
    VStack(spacing: 0) {
      entry("茶友名录", "person.2") { Directory() }
      entry("个人资料与偏好", "person.crop.circle") { MemberSettings(me: me) }
      entry("学生认证", "checkmark.seal") { MemberSettings(me: me, verification: true) }
      if account.permissions.flag("canModerateVerification") {
        entry("审核学生认证", "person.badge.shield.checkmark") { Reviews() }
      }
      entry("更多站点功能", "square.grid.2x2") { NativeDirectory() }
    }.background(Color.paper, in: RoundedRectangle(cornerRadius: 18))
  }
  func entry<V: View>(_ title: String, _ icon: String, @ViewBuilder destination: () -> V)
    -> some View
  {
    NavigationLink(destination: destination()) {
      HStack {
        Image(systemName: icon).frame(width: 25).foregroundStyle(Color.ink)
        Text(title)
        Spacer()
        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
      }.padding(15).contentShape(Rectangle())
    }.buttonStyle(.plain)
  }
}
struct MemberSettings: View {
  let me: Member
  var verification = false
  @EnvironmentObject var account: Account
  @StateObject private var op = OperationState()
  @State private var original: JSON = [:]
  @State private var nickname = ""
  @State private var bio = ""
  @State private var year = ""
  @State private var room = ""
  @State private var name = ""
  @State private var info = ""
  @State private var prefs = [String: Bool]()
  @State private var colorScheme = "auto"
  @State private var locale = ""
  @State private var confirm = false
  @State private var picking = false
  @State private var remove = false
  var changes: JSON {
    if verification {
      return [
        "wflsEnrollmentYear": Int(year.clean) ?? 0, "wflsClass": room.clean,
        "wflsRealName": name.clean,
      ]
    }
    var data: JSON = [:]
    if nickname.clean != original.string("nickname") {
      if nickname.clean.isEmpty {
        data["nickname"] = NSNull()
      } else {
        data["nickname"] = nickname.clean
      }
    }
    if bio != original.string("bio") { data["bio"] = bio }
    let originalPrefs = original.obj("preferences")
    var changed: JSON = prefs.filter { originalPrefs.flag($0.key) != $0.value }
    let baselineScheme = originalPrefs.string("colorScheme")
    if !baselineScheme.isEmpty && colorScheme != baselineScheme { changed["colorScheme"] = colorScheme }
    if locale != originalPrefs.string("locale") { changed["locale"] = locale.isEmpty ? NSNull() as Any : locale }
    if !changed.isEmpty { data["preferences"] = changed }
    return data
  }
  var valid: Bool {
    if !verification { return !changes.isEmpty }
    return (2015...2035).contains(Int(year.clean) ?? 0) && (1...50).contains(room.clean.count)
      && (1...50).contains(name.clean.count)
      && changes.keys.contains { changes.string($0) != original.string($0) }
  }
  var body: some View {
    Form {
      if original.isEmpty {
        Button("重新加载") { op.run { try await load() } }
      } else {
        if verification {
          Section {
            TextField("入学年份", text: $year)
              #if os(iOS)
                .keyboardType(.numberPad)
              #endif
            TextField("班级", text: $room)
            TextField("真实姓名", text: $name)
          } header: {
            Text(
              original.flag("wflsVerified")
                ? "认证已通过" : original.string("wflsRealName").isEmpty ? "提交学生认证" : "等待审核")
          } footer: {
            Text("资料仅本人和有审核权限的管理人员可见。已认证账号修改任一项后需重新审核。")
          }
        } else {
          profile
        }
        Section {
          Button(verification ? "提交认证资料" : "保存修改") {
            if verification { confirm = true } else { save() }
          }.disabled(!valid)
          if !info.isEmpty { Text(info).foregroundStyle(Color.ink) }
        }
      }
    }.inputForm().navigationTitle(verification ? "学生认证" : "个人资料与偏好")
      .task { if original.isEmpty { op.run { try await load() } } }
      .alert(
        original.flag("wflsVerified") ? "提交后将失去现有认证，直到重新审核通过。" : "确认提交认证资料？", isPresented: $confirm
      ) {
        Button("取消", role: .cancel) {}
        Button("提交") { save() }
      }
      .alert("移除当前头像？", isPresented: $remove) {
        Button("取消", role: .cancel) {}
        Button("移除", role: .destructive) { avatar(nil) }
      }
      .fileImporter(isPresented: $picking, allowedContentTypes: [.image]) { result in
        do { avatar(try result.get()) } catch { op.error = error.localizedDescription }
      }
      .working(op)
  }
  @ViewBuilder var profile: some View {
    Section("账号") {
      LabeledContent("用户名", value: original.string("username"))
      LabeledContent("邮箱", value: original.string("email"))
      if original["isEmailConfirmed"] as? Bool == false {
        Button("重新发送激活邮件") {
          op.run {
            _ = try await account.client.fetch("api/users/\(me.id)/send-confirmation", body: [:])
            info = "激活邮件已发送"
          }
        }
      }
      if original.flag("canEditAvatar") {
        HStack {
          Avatar(member: account.member, size: 48)
          Button("更换头像") { picking = true }
          if original.flag("hasUploadedAvatar") {
            Button("移除", role: .destructive) { remove = true }
          }
        }.buttonStyle(.borderless)
      }
      if original.flag("canEditNickname") { TextField("昵称", text: $nickname) }
      if original.flag("canEditBio") {
        TextField("个人简介", text: $bio, axis: .vertical).lineLimit(2...6)
      }
      NavigationLink("邮箱、密码和通知") { AccountSecurity(member: me) }
    }
    Section("偏好") {
      ForEach(["discloseOnline", "indexProfile", "followAfterReply", "followAfterCreate", "flarum-subscriptions.notify_for_all_posts", "flarum-realtime.typing-indicator-full", "hapticFeedback"], id: \.self) { k in
        if prefs[k] != nil {
          Toggle(
            [
              "discloseOnline": "公开在线状态", "indexProfile": "允许搜索引擎收录个人页",
              "followAfterReply": "回复后自动关注", "followAfterCreate": "发帖后自动关注",
              "flarum-subscriptions.notify_for_all_posts": "每条关注讨论的回复都发通知",
              "flarum-realtime.typing-indicator-full": "输入提示显示茶友名称", "hapticFeedback": "触感反馈",
            ][k] ?? k, isOn: Binding(get: { prefs[k] ?? false }, set: { prefs[k] = $0 }))
        }
      }
      if original.obj("preferences")["colorScheme"] != nil {
        Picker("配色", selection: $colorScheme) {
          Text("跟随系统").tag("auto")
          Text("浅色").tag("light")
          Text("深色").tag("dark")
        }
      }
      if account.permissions.flag("showLanguageSelector") {
        Picker("网页版语言", selection: $locale) {
          Text("站点默认").tag("")
          Text("简体中文").tag("zh-Hans")
          Text("English").tag("en")
          if !["", "zh-Hans", "en"].contains(locale) { Text(locale).tag(locale) }
        }
      }
    }
  }
  func load() async throws {
    let a = try await account.client.fetch("api/users/\(me.id)").obj("data").attrs
    guard !a.isEmpty else { throw TeaError("未收到账号信息") }
    original = a
    nickname = a.string("nickname")
    if nickname.isEmpty && a.string("displayName") != a.string("username") {
      nickname = a.string("displayName")
      original["nickname"] = nickname
    }
    bio = a.string("bio")
    year = a.string("wflsEnrollmentYear")
    room = a.string("wflsClass")
    name = a.string("wflsRealName")
    let saved = a.obj("preferences")
    prefs = saved.compactMapValues { $0 as? Bool }
    let scheme = saved.string("colorScheme")
    colorScheme = ["light", "dark"].contains(scheme) ? scheme : "auto"
    locale = saved.string("locale")
    account.colorScheme = colorScheme
  }
  func avatar(_ url: URL?) {
    op.run {
      if let url {
        _ = try await account.client.upload(url, avatarFor: me.id)
      } else {
        _ = try await account.client.fetch("api/users/\(me.id)/avatar", method: "DELETE")
      }
      await account.refresh()
      original["hasUploadedAvatar"] = url != nil
    }
  }
  func save() {
    op.run {
      try await account.client.patch("users", me.id, changes)
      info = verification ? "已提交，等待审核" : "已保存"
      await account.refresh()
      try await load()
    }
  }
}
struct Reviews: View {
  @EnvironmentObject var account: Account
  @StateObject private var op = OperationState()
  @State private var rows = [JSON]()
  @State private var target: JSON?
  var body: some View {
    List {
      ForEach(rows, id: \.identifier) { row in
        let a = row.attrs
        VStack(alignment: .leading, spacing: 8) {
          Text(a.string("username")).bold()
          Text(
            [a.string("enrollmentYear"), a.string("class"), a.string("realName")].joined(
              separator: " · "))
          Text(a.string("email")).font(.caption)
          Button("通过认证") { target = row }.disabled(row.identifier == account.member?.id)
        }
      }
    }.overlay {
      if rows.isEmpty && !op.busy { ContentUnavailableView("暂无待审核申请", systemImage: "tray") }
    }
    .navigationTitle("审核学生认证").task { reload() }.toolbar { Button("刷新") { reload() } }
    .alert(
      "通过 \(target?.attrs.string("username") ?? "") 的学生认证？",
      isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }),
      presenting: target
    ) { row in
      Button("取消", role: .cancel) {}
      Button("通过") {
        op.run {
          let result = try await account.client.fetch(
            "api/wfls-verification/approve", body: ["userId": row.identifier])
          guard result.flag("success") else { throw TeaError("审核未完成") }
          rows.removeAll { $0.identifier == row.identifier }
        }
      }
    }.working(op)
  }
  func reload() {
    op.run { rows = try await account.client.fetch("api/wfls-verification/pending").list("data") }
  }
}
