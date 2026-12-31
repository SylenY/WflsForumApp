import SwiftUI

extension Color {
  static let jade = Color(red: 0.055, green: 0.49, blue: 0.52)
  #if os(macOS)
    static let ink = Color(
      nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
          ? NSColor(srgbRed: 0.36, green: 0.85, blue: 0.79, alpha: 1)
          : NSColor(srgbRed: 0.02, green: 0.39, blue: 0.41, alpha: 1)
      })
    static let paper = Color(nsColor: .controlBackgroundColor)
    static let wash = Color(nsColor: .windowBackgroundColor)
  #else
    static let ink = Color(
      uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
          ? UIColor(red: 0.36, green: 0.85, blue: 0.79, alpha: 1)
          : UIColor(red: 0.02, green: 0.39, blue: 0.41, alpha: 1)
      })
    static let paper = Color(uiColor: .secondarySystemGroupedBackground)
    static let wash = Color(uiColor: .systemGroupedBackground)
  #endif
}
@MainActor final class Account: ObservableObject {
  @Published var client = Client()
  @Published var chat = Chat()
  private func resetViews() {
    chat.stop()
    chat = Chat()
    feedCache = FeedCache()
    epoch = UUID()
  }
  @Published var permissions: JSON = [:]
  @Published var colorScheme = "auto"
  @Published var member: Member?
  @Published var boards = [Board]()
  @Published var loginSheet = false
  @Published var composer = false
  var feedCache = FeedCache()
  private var firstPages: [FeedKey: Task<Document, Error>] = [:]
  // Scene startup and tab restoration can request the same first page concurrently.
  func firstPage(_ key: FeedKey, board: Board?, refresh: Bool) async throws -> FeedPage {
    if !refresh, let page = feedCache[key], page.isFresh() { return page }
    let task: Task<Document, Error>
    let owner = firstPages[key] == nil
    if let current = firstPages[key] {
      task = current
    } else {
      task = Task { [client] in
        try await client.topics(board: board, search: key.search, offset: 0,
                                sort: key.sort, following: key.following)
      }
      firstPages[key] = task
    }
    defer { if owner { firstPages[key] = nil } }
    let doc = try await task.value
    guard key.session == epoch, key.revision == revision else { throw CancellationError() }
    var page = FeedPage()
    page.apply(doc, reset: true)
    feedCache[key] = page
    return page
  }
  @Published var revision = 0 { didSet { feedCache = FeedCache() } }
  @Published var epoch = UUID()
  @Published private(set) var initialAccountResolved = false
  @Published var busy = false
  @Published var problem: String?
  func refresh() async {
    guard !busy else { return }
    busy = true
    defer { busy = false; initialAccountResolved = true }
    problem = nil
    do {
      let initial = client
      let doc = try await Document(initial.fetch("api", ["include": "actor"]))
      let profile = doc.actor
      guard client === initial else { return }
      if member?.id != profile?.id || member?.verified != profile?.verified
        || member?.admin != profile?.admin
      {
        resetViews()
      }
      let newPermissions = doc.raw.obj("data").attrs
      if !permissions.isEmpty && !NSDictionary(dictionary: permissions).isEqual(to: newPermissions) {
        revision += 1
      }
      permissions = newPermissions
      member = profile
      colorScheme = doc.actorPreferences.string("colorScheme")
      initialAccountResolved = true
      let fetched = try await initial.boards()
      guard client === initial else { return }
      boards = fetched
    } catch { problem = error.localizedDescription }
  }
  func completeEmailAction(_ token: String, password: String?) async throws {
    let next = Client(restore: false)
    let profile = try await next.completeEmailAction(token, password: password)
    client.forget()
    client = next
    member = profile
    permissions = [:]
    boards = []
    loginSheet = false
    resetViews()
    await refresh()
  }
  func login(_ name: String, _ password: String, email: String? = nil) async throws {
    let suggestedQuestion = member == nil ? chat.draft : ""
    let next = Client(restore: false)
    let profile: Member
    if let email {
      profile = try await next.register(name, email, password)
    } else {
      profile = try await next.login(name, password)
    }
    permissions = [:]
    client = next
    member = profile
    boards = []
    resetViews()
    chat.draft = suggestedQuestion
    loginSheet = false
    problem = nil
    do {
      let info = try await next.fetch("api")
      if client === next { permissions = info.obj("data").attrs }
      let result = try await next.boards()
      if client === next { boards = result }
    } catch { problem = error.localizedDescription }
  }
  func logout() {
    let old = client
    old.forget()
    client = Client(restore: false)
    permissions = [:]
    member = nil
    colorScheme = "auto"
    boards = []
    resetViews()
    problem = nil
    Task { await old.logout() }
    Task { await refresh() }
  }
  func compose() { if member == nil { loginSheet = true } else { composer = true } }
}

enum SectionID: String, CaseIterable, Identifiable {
  case forum = "茶馆"
  case story = "说书人"
  case messages = "消息"
  case profile = "我的"
  var id: Self { self }
  var symbol: String {
    switch self {
    case .forum: "cup.and.saucer.fill"
    case .story: "book.pages.fill"
    case .messages: "bubble.left.and.bubble.right.fill"
    case .profile: "person.crop.circle"
    }
  }
}
@main struct TeaHouseApp: App {
  @StateObject private var account = Account()
  var body: some Scene {
    #if os(macOS)
      Window("武外茶馆", id: "main") {
        Root().environmentObject(account).frame(minWidth: 900, minHeight: 580)
      }
      .defaultSize(width: 1180, height: 780)
    #else
      WindowGroup { Root().environmentObject(account) }
    #endif
  }
}
struct Root: View {
  @EnvironmentObject var account: Account
  @State private var destination: LinkedDestination?
  @State private var tab: SectionID = .forum
  @State private var messagePane: MessagePane = .dialogs
  @State private var messageStack = UUID()
  private var messages: some View {
    MessageCenter(pane: $messagePane).id(messageStack)
  }
  @State private var board: Board?
  @State private var following = false
  @StateObject private var realtime = Realtime()
  @StateObject private var forumAdmin = ForumAdminStore()
  @Environment(\.scenePhase) private var phase
  @ViewBuilder private var forumFeed: some View {
    if account.initialAccountResolved { Feed(board: $board, following: $following) }
    else { ProgressView("正在打开茶馆…").frame(maxWidth: .infinity, maxHeight: .infinity) }
  }
  var body: some View {
    shell.tint(.ink).preferredColorScheme(account.colorScheme == "light" ? .light : account.colorScheme == "dark" ? .dark : nil).task { await account.refresh() }
      .task(id: socketKey) {
        realtime.configure(client: account.client, attrs: account.permissions, user: account.member, active: phase == .active)
      }
      .safeAreaInset(edge: .top, spacing: 0) {
        if realtime.toast && account.member != nil {
          HStack {
            Button("有新的茶馆通知", systemImage: "bell.badge") {
              realtime.clearToast()
              _ = route(Client.forum.appendingPathComponent("notifications"))
            }.buttonStyle(.plain)
            Spacer()
            Button("关闭通知提示", systemImage: "xmark") { realtime.clearToast() }.labelStyle(.iconOnly).buttonStyle(.plain)
          }.padding(12).background(.regularMaterial)
        }
      }
      .sheet(isPresented: $account.loginSheet) { Login() }
      .sheet(isPresented: $account.composer) { Compose(topic: nil, preferred: board) }
      .onChange(of: account.epoch) { board = nil; following = false; destination = nil; forumAdmin.clear() }
      .sheet(item: $destination) { NativeDestination(destination: $0) }
      .environment(\.openURL, OpenURLAction { route($0) })
      .onOpenURL { _ = route($0) }
      .environmentObject(realtime)
      .environmentObject(forumAdmin)
  }
  private var socketKey: String {
    [RealtimeProtocol.url(account.permissions)?.absoluteString ?? "", account.epoch.uuidString,
     account.member?.id ?? "", phase == .active ? "active" : "inactive",
     String(describing: account.permissions["flarum-realtime.index-typing-tags"] ?? [])].joined(separator: "|")
  }
  private func route(_ url: URL) -> OpenURLAction.Result {
    guard Client.isSite(url) else { return url.scheme == "https" ? .systemAction : .discarded }
    switch NativeRoute(url) {
    case .feed: destination = nil; board = nil; following = false; tab = .forum
    case .following: destination = nil; board = nil; following = true; tab = .forum
    case .story: destination = nil; tab = .story
    case .dialogs, .notifications:
      destination = nil
      messagePane = NativeRoute(url) == .notifications ? .notifications : .dialogs
      messageStack = UUID()
      tab = .messages
    case .board(let slug):
      if let match = account.boards.first(where: { $0.slug == slug }) {
        destination = nil; board = match; tab = .forum
      } else { destination = LinkedDestination(url: url) }
    default: destination = LinkedDestination(url: url)
    }
    return .handled
  }
  @ViewBuilder var shell: some View {
    #if os(macOS)
      NavigationSplitView {
        List {
          Section("武外茶馆") {
            ForEach(SectionID.allCases) { item in
              side(item.rawValue, item.symbol, tab == item && (tab != .forum || board == nil)) {
                tab = item
                board = nil
              }
            }
          }
          Section("板块") {
            ForEach(account.boards) { b in
              side(b.name, b.symbol, tab == .forum && b == board) {
                tab = .forum
                board = b
              }
            }
          }
        }.listStyle(.sidebar).navigationSplitViewColumnWidth(min: 166, ideal: 194, max: 280)
          .safeAreaInset(edge: .bottom) {
            Button {
              tab = .profile
            } label: {
              HStack {
                Avatar(member: account.member)
                Text(account.member?.name ?? "访客").lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right")
              }.padding()
            }.buttonStyle(.plain)
          }
      } detail: {
        Group {
          switch tab {
          case .forum: forumFeed
          case .story: Story(chat: account.chat)
          case .messages: messages
          case .profile: Profile()
          }
        }.id(account.epoch)
      }.toolbar {
        ToolbarItem {
          Button {
            tab = .forum
            account.compose()
          } label: {
            Label("发帖", systemImage: "square.and.pencil")
          }.keyboardShortcut("n").help("发帖")
        }
      }
    #else
      TabView(selection: $tab) {
        forumFeed.tabItem { Label("茶馆", systemImage: SectionID.forum.symbol) }.tag(
          SectionID.forum)
        Story(chat: account.chat).tabItem { Label("说书人", systemImage: SectionID.story.symbol) }.tag(
          SectionID.story)
        messages.tabItem { Label("消息", systemImage: SectionID.messages.symbol) }.tag(SectionID.messages)
        Profile().tabItem { Label("我的", systemImage: SectionID.profile.symbol) }.tag(
          SectionID.profile)
      }.id(account.epoch)
    #endif
  }
  #if os(macOS)
    func side(_ name: String, _ icon: String, _ active: Bool, _ action: @escaping () -> Void)
      -> some View
    {
      Button(action: action) {
        Label(name, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading).padding(7)
          .contentShape(Rectangle())
      }
      .accessibilityAddTraits(active ? .isSelected : [])
      .buttonStyle(.plain).foregroundStyle(active ? Color.ink : Color.primary).background(
        active ? Color.jade.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
    }
  #endif
}
struct Avatar: View {
  let member: Member?
  var size: CGFloat = 32
  var body: some View {
    ZStack {
      Circle().fill(Color.jade.opacity(0.13))
      Text(String((member?.name ?? "茶").prefix(1))).font(
        .system(size: size * 0.44, weight: .semibold)
      ).foregroundStyle(Color.ink)
      if let url = member?.avatar {
        AsyncImage(url: url) { phase in
          if let image = phase.image { image.resizable().scaledToFill() }
        }
      }
    }.frame(width: size, height: size).clipShape(Circle()).accessibilityHidden(true)
  }
}
struct Retry: View {
  let message: String
  let retry: () -> Void
  var body: some View {
    VStack(spacing: 12) {
      Text(message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
      Button("重试", action: retry).buttonStyle(.bordered)
    }.padding().frame(maxWidth: .infinity)
  }
}
struct Banner: View {
  let icon: String, title: String, subtitle: String
  var body: some View {
    VStack(spacing: 12) {
      Image(systemName: icon).font(.system(size: 34, weight: .medium)).foregroundStyle(.white)
        .frame(width: 76, height: 76).background(
          LinearGradient(
            colors: [.jade, Color(red: 0.04, green: 0.28, blue: 0.32)], startPoint: .topLeading,
            endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 23))
      Text(title).font(.title2.bold()).multilineTextAlignment(.center)
      Text(subtitle).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }.padding(.vertical, 22).frame(maxWidth: .infinity)
  }
}
#if os(iOS)
  struct HideKeyboard: View {
    let action: () -> Void
    var body: some View {
      Button(action: action) { Label("收起键盘", systemImage: "keyboard.chevron.compact.down") }
        .accessibilityLabel("收起键盘")
    }
  }
#endif
struct Login: View {
  private enum Field { case username, password }
  @FocusState private var field: Field?
  @EnvironmentObject var account: Account
  @Environment(\.dismiss) var dismiss
  @State private var username = ""
  @State private var password = ""
  @State private var errorText = ""
  @State private var busy = false
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 16) {
          Banner(icon: "cup.and.saucer.fill", title: "欢迎回到茶馆", subtitle: "登录武外茶馆账号，参与讨论或使用说书人。")
          TextField("用户名或邮箱", text: $username).textContentType(.username).autocorrectionDisabled()
            .focused($field, equals: .username).submitLabel(.next).onSubmit { field = .password }
            .disabled(busy)
            #if os(iOS)
              .textInputAutocapitalization(.never)
            #endif
          SecureField("密码", text: $password).textContentType(.password).focused(
            $field, equals: .password
          ).submitLabel(.go).onSubmit(submit).disabled(busy)
          if !errorText.isEmpty { Text(errorText).foregroundStyle(.red) }
          Button(action: submit) { Text(busy ? "正在登录…" : "登录").frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent).tint(.jade).disabled(
              busy || username.clean.isEmpty || password.isEmpty)
          HStack(spacing: 24) {
            if account.permissions["allowSignUp"] as? Bool != false {
              NavigationLink("注册账号") { Enrollment(register: true) }
            }
            NavigationLink("忘记密码") { Enrollment(register: false) }
          }.disabled(busy)
          NavigationLink("处理邮箱验证或密码重置链接") {
            Form { EmailLinkEntry() }.inputForm().navigationTitle("邮件链接")
          }.disabled(busy)
        }.textFieldStyle(.roundedBorder).controlSize(.large).frame(maxWidth: 430).padding(24).frame(
          maxWidth: .infinity)
      }.scrollDismissesKeyboard(.interactively).contentShape(Rectangle()).onTapGesture {
        field = nil
      }.toolbar {
        #if os(iOS)
          if field != nil {
            ToolbarItem(placement: .topBarTrailing) { HideKeyboard { field = nil } }
          }
        #endif
        ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
      }
    }.interactiveDismissDisabled(busy)
      #if os(macOS)
        .frame(width: 470, height: 510)
      #endif
  }
  func submit() {
    guard !busy, !username.clean.isEmpty, !password.isEmpty else { return }
    field = nil
    busy = true
    errorText = ""
    Task {
      defer {
        busy = false
        password = ""
      }
      do { try await account.login(username.clean, password) } catch {
        errorText = error.localizedDescription
      }
    }
  }
}
struct Profile: View {
  @EnvironmentObject var account: Account
  @State private var confirm = false
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 18) {
          if let me = account.member {
            Avatar(member: me, size: 80).padding(.top, 30)
            Text(me.name).font(.title.bold()).multilineTextAlignment(.center)
            Label(
              me.admin ? "管理员" : me.verified ? "已通过学生认证" : "尚未通过学生认证",
              systemImage: me.verified || me.admin ? "checkmark.seal.fill" : "person.crop.circle"
            ).foregroundStyle(Color.ink)
            HStack {
              metric("主题", me.topics)
              Divider()
              metric("帖子", me.posts)
              Divider()
              metric("积分", me.points)
            }.padding().background(Color.paper, in: RoundedRectangle(cornerRadius: 20))
            ProfileActions(me: me)
            Button("刷新账号状态") { Task { await account.refresh() } }.disabled(account.busy)
            Button("退出登录", role: .destructive) { confirm = true }.buttonStyle(.bordered).tint(.red)
              .disabled(
                account.busy)
          } else {
            Banner(
              icon: "person.crop.circle", title: "来茶馆坐坐",
              subtitle: "游客可以浏览帖子。登录后就能发帖和回复，完成学生认证后还可以使用说书人。")
            Button("登录茶馆") { account.loginSheet = true }.controlSize(.large).buttonStyle(
              .borderedProminent
            ).tint(.jade).disabled(account.busy)
          }
          if let problem = account.problem {
            Retry(message: problem) { Task { await account.refresh() } }
          }
          Divider()
          NavigationLink("更多功能") { NativeDirectory() }
          Text(
            "武外茶馆  ·  \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")"
          ).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: 520).padding(24).frame(maxWidth: .infinity)
      }.background(Color.wash).navigationTitle("我的")
    }.alert("退出当前茶馆账号？", isPresented: $confirm) {
      Button("取消", role: .cancel) {}
      Button("退出登录", role: .destructive) { account.logout() }
    }
  }
  func metric(_ name: String, _ value: String) -> some View {
    VStack {
      Text(value.isEmpty ? "–" : value).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.65)
      Text(name).font(.caption).foregroundStyle(.secondary)
    }.frame(maxWidth: .infinity)
  }
}
