import SwiftUI

// Each page retains its included resources, even when the same person appears on later pages.
struct PageRow: Identifiable {
  let data: JSON, document: Document
  var id: String { data.identifier }
  var a: JSON { data.attrs }
}
struct Pages<Row: View>: View {
  let path: String, params: [String: String], empty: String, revision: Int
  @ViewBuilder let content: (PageRow) -> Row
  @EnvironmentObject var account: Account
  @State private var rows = [PageRow]()
  @State private var nextPage: [String: String]?
  @State private var busy = true
  @State private var failure = ""
  @State private var requestID = UUID()
  private var key: String {
    path + String(revision) + params.sorted { $0.key < $1.key }.description
  }
  var body: some View {
    List {
      ForEach(rows, content: content)
      if busy {
        ProgressView().frame(maxWidth: .infinity)
      } else if !failure.isEmpty {
        Retry(message: failure) { Task { await load(rows.isEmpty) } }
      } else if nextPage != nil {
        Button("加载更多") { Task { await load(false) } }
      }
    }.overlay {
      if !busy && rows.isEmpty && failure.isEmpty {
        ContentUnavailableView(empty, systemImage: "tray")
      }
    }
    .task(id: key) { await load(true) }.refreshable { await load(true) }.scrollDismissesKeyboard(
      .interactively
    )
    .toolbar {
      ToolbarItem {
        Button {
          Task { await load(true) }
        } label: {
          Label("刷新", systemImage: "arrow.clockwise")
        }.disabled(busy)
      }
    }
  }
  func load(_ reset: Bool) async {
    if !reset && busy { return }
    let token = UUID()
    requestID = token
    busy = true
    failure = ""
    if reset {
      rows = []
      nextPage = nil
    }
    defer { if requestID == token { busy = false } }
    do {
      if params["filter[q]"] != nil { try await Task.sleep(for: .milliseconds(300)) }
      let query = params.merging(nextPage ?? [:]) { _, next in next }
      let doc = try await Document(account.client.fetch("api/" + path, query))
      guard requestID == token else { return }
      let data = doc.raw.list("data")
      var seen = Set(rows.map(\.id))
      rows += data.filter { seen.insert($0.identifier).inserted }.map {
        PageRow(data: $0, document: doc)
      }
      let page = doc.nextPage
      nextPage = data.isEmpty || page == nextPage ? nil : page
    } catch { if requestID == token && !Task.isCancelled { failure = error.localizedDescription } }
  }
}
struct Inbox: View {
  @EnvironmentObject private var realtime: Realtime
  @EnvironmentObject var account: Account
  @StateObject private var op = OperationState()
  @State private var revision = 0
  @State private var clear = false
  @State private var topic: Topic?
  @State private var seen = Set<String>()
  let labels = [
    "discussionRenamed": "更改了主题标题", "postLiked": "赞了你的帖子", "postMentioned": "回复了你的帖子",
    "userMentioned": "提到了你", "newPost": "回复了关注的讨论", "discussionLocked": "更改了锁定状态",
    "wflsVerificationSubmitted": "提交了学生认证", "postUpvoted": "赞同你的帖子", "postDownvoted": "反对你的帖子",
  ]
  var body: some View {
    Pages(path: "notifications", params: [:], empty: "暂无通知", revision: revision + realtime.notifications) { row in
      let subject = row.document.resource(row.data.relation("subject").obj("data")) ?? [:]
      let discussion =
        subject.string("type") == "discussions"
        ? subject : row.document.resource(subject.relation("discussion").obj("data")) ?? [:]
      let from = row.document.user(row.data, "fromUser")
      Button {
        op.run {
          if !row.a.flag("isRead") && !seen.contains(row.id) {
            try await account.client.patch("notifications", row.id, ["isRead": true])
            seen.insert(row.id)
          }
          if !discussion.identifier.isEmpty {
            topic = try await Document(
              account.client.fetch(
                "api/discussions/" + discussion.identifier, ["include": "user,tags"])
            ).topics.first
          }
        }
      } label: {
        HStack {
          Avatar(member: from)
          VStack(alignment: .leading, spacing: 5) {
            Text(
              (from?.name ?? "茶馆") + " · "
                + (labels[row.a.string("contentType")] ?? row.a.string("contentType"))
            ).font(.headline)
            if !discussion.attrs.string("title").isEmpty {
              Text(discussion.attrs.string("title")).lineLimit(2)
            }
            Text(timestamp(row.a.string("createdAt"))).font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          if !row.a.flag("isRead") && !seen.contains(row.id) {
            Circle().fill(Color.ink).frame(width: 9, height: 9).accessibilityLabel("未读")
          }
        }
      }.buttonStyle(.plain)
    }.navigationTitle("通知中心").navigationDestination(item: $topic) { ThreadView(topic: $0) }
      .toolbar {
        ToolbarItem {
          Menu {
            Button("全部已读") { all(false) }
            Button("清空通知", role: .destructive) { clear = true }
          } label: {
            Label("管理通知", systemImage: "ellipsis.circle")
          }
        }
      }
      .alert("清空全部通知？", isPresented: $clear) {
        Button("取消", role: .cancel) {}
        Button("清空", role: .destructive) { all(true) }
      }.working(op)
  }
  func all(_ delete: Bool) {
    op.run {
      if delete {
        _ = try await account.client.fetch("api/notifications", method: "DELETE")
      } else {
        _ = try await account.client.fetch("api/notifications/read", body: [:])
      }
      revision += 1
    }
  }
}
struct Directory: View {
  @State private var search = ""
  var body: some View {
    Pages(
      path: "users", params: search.clean.isEmpty ? [:] : ["filter[q]": search.clean],
      empty: "没有找到茶友", revision: 0
    ) { row in
      let member = Member(row.data)
      NavigationLink {
        PublicMember(member: member)
      } label: {
        HStack {
          Avatar(member: member)
          VStack(alignment: .leading) {
            Text(member.name).bold()
            Text("@" + row.a.string("username")).font(.caption).foregroundStyle(.secondary)
          }
        }
      }
    }.searchable(text: $search, prompt: "搜索茶友").navigationTitle("茶友名录")
  }
}
struct PublicMember: View {
  let member: Member
  @EnvironmentObject var account: Account
  @State private var row: JSON?
  private var data: JSON { row?.attrs ?? [:] }
  private var current: Member { row.map(Member.init) ?? member }
  @StateObject private var op = OperationState()
  var body: some View {
    Form {
      Section {
        Avatar(member: current, size: 64)
        Text(current.name).font(.title.bold())
        Text(data.string("bioHtml").plain).textSelection(.enabled)
        LabeledContent("主题", value: data.string("discussionCount"))
        LabeledContent("帖子", value: data.string("commentCount"))
        LabeledContent("积分", value: data.string("points"))
      }
      if data.flag("canMessage") && account.member?.id != member.id {
        NavigationLink("发送私信") { MessageRoom(title: member.name, recipient: member.id) }
      }
      if ["canEditCredentials", "canEditGroups", "canEditAvatar", "canSuspend", "canDelete"].contains(where: data.flag) {
        NavigationLink("管理茶友") { MemberManagement(id: member.id) { row = $0 } }
      }
      let slug = data.string("slug")
      if !slug.isEmpty {
        Section("活动") {
          NavigationLink("主题") { MemberActivity(member: member, slug: slug, kind: "discussions") }
          NavigationLink("帖子") { MemberActivity(member: member, slug: slug, kind: "posts") }
          if account.permissions.flag("canViewUserBadges") {
            NavigationLink("徽章") { MemberActivity(member: member, slug: slug, kind: "badges") }
          }
        }
      }
    }.inputForm().navigationTitle("茶友资料").task {
      op.run { row = try await account.client.fetch("api/users/" + member.id, ["include": "groups"]).obj("data") }
    }.working(op)
  }
}
struct Dialogs: View {
  @EnvironmentObject private var realtime: Realtime
  @EnvironmentObject var account: Account
  @State private var revision = 0
  @StateObject private var op = OperationState()
  var body: some View {
    Pages(
      path: "dialogs", params: ["include": "lastMessage.user,users", "sort": "-lastMessageAt"],
      empty: "暂无私信", revision: revision + realtime.messages
    ) { row in
      let participants = row.document.related(row.data, "users").map(Member.init).filter {
        $0.id != account.member?.id
      }
      let others = participants.map(\.name).joined(separator: "、")
      let title =
        row.a.string("title").isEmpty ? (others.isEmpty ? "私信" : others) : row.a.string("title")
      let last = row.document.resource(row.data.relation("lastMessage").obj("data"))
      NavigationLink {
        MessageRoom(title: title, dialog: row.id, canSend: row.a.flag("canSendMessage"))
      } label: {
        HStack(spacing: 12) {
          Avatar(member: participants.first, size: 46)
          VStack(alignment: .leading, spacing: 5) {
            HStack {
              Text(title).font(.headline).lineLimit(1)
              Spacer()
              Text(timestamp(row.a.string("lastMessageAt"))).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
              Text(last?.attrs.string("contentHtml").plain ?? "").lineLimit(1).foregroundStyle(.secondary)
              Spacer()
              if let count = row.a["unreadCount"] as? Int, count > 0 {
                Text(String(count)).font(.caption.bold()).padding(.horizontal, 7).padding(.vertical, 2)
                  .background(Color.ink, in: Capsule()).foregroundStyle(Color.paper)
              }
            }
          }
        }.padding(.vertical, 5)
      }
    }.navigationTitle("私信").toolbar {
      ToolbarItem {
        NavigationLink { Directory() } label: { Label("新私信", systemImage: "square.and.pencil") }
      }
      ToolbarItem {
        Button {
          op.run {
            _ = try await account.client.fetch("api/dialogs/read", body: [:])
            revision += 1
          }
        } label: { Label("全部已读", systemImage: "checkmark.circle") }
      }
    }.working(op)
  }
}
