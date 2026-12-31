import SwiftUI

struct LinkedDestination: Identifiable {
  let url: URL
  var id: URL { url }
}

struct NativeLink<Label: View>: View {
  let url: URL
  let label: () -> Label
  @Environment(\.openURL) private var openURL
  init(_ url: URL, @ViewBuilder label: @escaping () -> Label) {
    self.url = url
    self.label = label
  }
  var body: some View { Button { openURL(url) } label: { label() } }
}

struct NativeDestination: View {
  let destination: LinkedDestination
  @EnvironmentObject private var account: Account
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    NavigationStack {
      screen.toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
      }
    }
    #if os(macOS)
      .frame(minWidth: 520, idealWidth: 700, minHeight: 440, idealHeight: 630)
    #endif
  }
  @ViewBuilder private var screen: some View {
    switch NativeRoute(destination.url) {
    case .topic(let key, let post): RoutedRecord(key: key, post: post)
    case .member(let slug, let kind): RoutedRecord(key: slug, member: true, kind: kind)
    case .members: Directory()
    case .dialogs: signedIn { Dialogs() }
    case .notifications: signedIn { Inbox() }
    case .settings: signedIn { if let member = account.member { MemberSettings(me: member) } }
    case .polls(let id): PollDirectory(id: id)
    case .pollComposer: PollDirectory(startComposing: true)
    case .pollGroups(let id): if let id { PollGroupDetails(id: id) } else { PollGroups() }
    case .pollGroupComposer: PollGroups(startComposing: true)
    case .badges: BadgeCatalog()
    case .badge(let slug): RoutedBadge(slug: slug)
    case .rankings: Rankings()
    case .uploads: signedIn { if let member = account.member { UploadLibrary(member: member) } }
    case .forumAdmin: ForumAdministration()
    case .aiAdmin: StoryAdministration()
    case .confirm(let token): EmailAction(token: token, reset: false)
    case .reset(let token): EmailAction(token: token, reset: true)
    default:
      ContentUnavailableView("此链接暂无原生页面", systemImage: "link", description: Text("可复制链接留待处理。"))
        .toolbar { ToolbarItem { ShareLink(item: destination.url) } }
    }
  }
  @ViewBuilder private func signedIn<V: View>(@ViewBuilder content: () -> V) -> some View {
    if account.member != nil { content() }
    else { ContentUnavailableView("请先登录茶馆", systemImage: "person.crop.circle") }
  }
}

struct RoutedRecord: View {
  let key: String
  var post: Int? = nil
  var member = false
  var kind: String? = nil
  @EnvironmentObject private var account: Account
  @State private var topic: Topic?
  @State private var user: Member?
  @State private var failure = ""
  var body: some View {
    Group {
      if let topic { ThreadView(topic: topic, near: post) }
      else if let user {
        if let kind, ["posts", "discussions", "badges"].contains(kind) { MemberActivity(member: user, slug: key, kind: kind) }
        else { PublicMember(member: user) }
      } else if !failure.isEmpty { Retry(message: failure) { Task { await load() } }.padding() }
      else { ProgressView().padding() }
    }.task(id: key) { await load() }
  }
  private func load() async {
    failure = ""
    do {
      if member {
        let doc = try await account.client.fetch("api/users/" + key, Int(key) == nil ? ["bySlug": "true"] : [:])
        let row = doc.obj("data")
        guard !row.identifier.isEmpty else { throw TeaError("找不到茶友") }
        user = Member(row)
      } else {
        let prefix = String(key.prefix(while: { $0.isASCII && $0.isNumber }))
        let recordID = !prefix.isEmpty && (prefix == key || key.dropFirst(prefix.count).first == "-") ? prefix : key
        var query = ["include": "user,tags,firstPost"]
        if recordID == key && Int(key) == nil { query["bySlug"] = "true" }
        let doc = try await Document(account.client.fetch("api/discussions/" + recordID, query))
        guard let result = doc.topics.first else { throw TeaError("找不到讨论") }
        topic = result
      }
    } catch { failure = error.localizedDescription }
  }
}

struct NativePhoto: View {
  let url: URL
  @State private var showing = false
  var body: some View {
    Button { showing = true } label: { preview(420) }
      .buttonStyle(.plain).accessibilityLabel("查看大图")
      .sheet(isPresented: $showing) {
        NavigationStack {
          ScrollView([.vertical, .horizontal]) { preview(nil).padding() }
            .navigationTitle("图片")
            .toolbar {
              ToolbarItem(placement: .cancellationAction) { Button("关闭") { showing = false } }
              ToolbarItem { ShareLink(item: url) }
            }
        }
        #if os(macOS)
          .frame(minWidth: 450, minHeight: 420)
        #endif
      }
  }
  private func preview(_ height: CGFloat?) -> some View {
    AsyncImage(url: url) { phase in
      switch phase {
      case .success(let image): image.resizable().scaledToFit().frame(maxHeight: height)
      case .failure: Label("图片加载失败", systemImage: "photo")
      default: ProgressView()
      }
    }.clipShape(RoundedRectangle(cornerRadius: 12))
  }
}
