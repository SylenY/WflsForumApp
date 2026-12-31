import SwiftUI

struct NativeDirectory: View {
  @EnvironmentObject var account: Account
  var body: some View {
    List {
      Section("茶馆") {
        if account.permissions.flag("globalPollsEnabled") || account.permissions.flag("canStartGlobalPolls") {
          NavigationLink("投票大厅") { PollDirectory() }
        }
        if account.permissions.flag("canViewBadges") {
          NavigationLink("徽章") { BadgeCatalog() }
        }
        if account.permissions.flag("canViewRankingPage") {
          NavigationLink("排行榜") { Rankings() }
        }
        NavigationLink("茶友名录") { Directory() }
        if let me = account.member {
          if account.permissions.flag("fof-upload.canUpload") || account.permissions.flag("fof-upload.canDownload") {
            NavigationLink("我的上传") { UploadLibrary(member: me) }
          }
          NavigationLink("账号安全") { AccountSecurity(member: me) }
        }
      }
      if account.permissions.flag("canViewFlags") || account.member?.admin == true {
        Section("管理") {
          if account.permissions.flag("canViewFlags") {
            NavigationLink("举报队列") { FlagQueue() }
          }
          if account.member?.admin == true {
            NavigationLink("茶馆管理") { ForumAdministration() }
            NavigationLink("说书人管理") { StoryAdministration() }
          }
        }
      }
    }.navigationTitle("更多功能")
  }
}

struct Rankings: View {
  var body: some View {
    Pages(path: "users", params: ["sort": "-votes", "filter[rankable]": "1", "include": "ranks"], empty: "暂无排名", revision: 0) { row in
      let member = Member(row.data)
      NavigationLink {
        PublicMember(member: member)
      } label: {
        HStack {
          Avatar(member: member)
          Text(member.name)
          Spacer()
          Text(row.a.string("votes") + " 票").foregroundStyle(.secondary).monospacedDigit()
        }
      }
    }.navigationTitle("排行榜")
  }
}

struct BadgeCatalog: View {
  var body: some View {
    Pages(path: "badges", params: [:], empty: "暂无徽章", revision: 0) { row in
      NavigationLink {
        BadgeRecipients(badge: row)
      } label: {
        BadgeLabel(attributes: row.a)
      }
    }.navigationTitle("徽章")
  }
}

struct BadgeLabel: View {
  let attributes: JSON
  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: 4) {
        Text(attributes.string("name")).font(.headline)
        let detail = attributes.string("description").plain
        if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
      }
    } icon: {
      Image(systemName: "medal").foregroundStyle(Color.ink)
    }
  }
}

struct RoutedBadge: View {
  let slug: String
  @EnvironmentObject private var account: Account
  @State private var badge: PageRow?
  @State private var failure = ""

  var body: some View {
    Group {
      if let badge { BadgeRecipients(badge: badge) }
      else if !failure.isEmpty { Retry(message: failure) { Task { await load() } }.padding() }
      else { ProgressView().padding() }
    }.task(id: slug) { await load() }
  }

  private func load() async {
    failure = ""
    do {
      var query: [String: String] = [:]
      var visited: [[String: String]] = []
      while !visited.contains(query) {
        try Task.checkCancellation()
        visited.append(query)
        let document = try await Document(account.client.fetch("api/badges", query))
        if let row = document.raw.list("data").first(where: { $0.attrs.string("slug") == slug }) {
          badge = PageRow(data: row, document: document)
          return
        }
        guard let next = document.nextPage else { break }
        query = next
      }
      failure = "找不到徽章"
    } catch where Task.isCancelled {} catch { failure = error.localizedDescription }
  }
}

struct BadgeRecipients: View {
  let badge: PageRow
  var body: some View {
    Pages(path: "user-badges", params: ["filter[badge]": badge.id, "include": "badge,user"], empty: "暂无茶友获得这枚徽章", revision: 0) { row in
      if let member = row.document.user(row.data) {
        NavigationLink { PublicMember(member: member) } label: {
          HStack { Avatar(member: member); Text(member.name) }
        }
      }
    }.navigationTitle(badge.a.string("name"))
  }
}

struct MemberActivity: View {
  let member: Member, slug: String, kind: String
  var body: some View {
    switch kind {
    case "discussions":
      Pages(path: "discussions", params: ["filter[author]": slug, "include": "user,tags"], empty: "暂无主题", revision: 0) { row in
        if let topic = Document(["data": row.data, "included": row.document.raw.list("included")]).topics.first {
          NavigationLink { ThreadView(topic: topic) } label: { TopicCard(topic: topic, selected: false) }
        }
      }.navigationTitle("\(member.name)的主题")
    case "badges":
      MemberBadges(member: member)
    default:
      Pages(path: "posts", params: ["filter[author]": slug, "sort": "-createdAt", "include": "discussion"], empty: "暂无帖子", revision: 0) { row in
        let ref = row.data.relation("discussion").obj("data")
        if !ref.identifier.isEmpty {
          let base = Client.forum.appendingPathComponent("d").appendingPathComponent(ref.identifier)
          let label = row.document.resource(ref)?.attrs.string("title") ?? "讨论"
          NativeLink(row.a.string("number").isEmpty ? base : base.appendingPathComponent(row.a.string("number"))) {
            VStack(alignment: .leading, spacing: 4) {
              Text(label).font(.headline)
              Text(row.a.string("contentHtml").plain).lineLimit(3).foregroundStyle(.secondary)
            }
          }
        }
      }.navigationTitle("\(member.name)的帖子")
    }
  }
}

struct PollDirectory: View {
  @EnvironmentObject var account: Account
  var id: String? = nil
  var startComposing = false
  @State private var selected: Poll?
  @State private var error = ""
  @State private var revision = 0
  @State private var creating = false
  @State private var offeredComposer = false
  var body: some View {
    Group {
      if let id {
        ScrollView {
          if let selected { PollPanel(poll: selected).padding() }
          else if !error.isEmpty { Retry(message: error) { Task { await load(id) } }.padding() }
          else { ProgressView().padding() }
        }.task(id: id) { await load(id) }
      } else {
        Pages(path: "polls", params: ["include": ""], empty: "暂无全站投票", revision: revision) { row in
          if row.a.flag("isGlobal") {
            NavigationLink { PollDirectory(id: row.id) } label: {
              VStack(alignment: .leading) {
                Text(row.a.string("question"))
                if row.a.flag("isDraft") {
                  Text(row.a.string("scheduledPublishAt").isEmpty ? "草稿" : "已安排发布").font(.caption).foregroundStyle(.secondary)
                }
              }
            }
          }
        }.toolbar {
          if account.permissions.flag("canViewPollGroups") || account.permissions.flag("canStartPollGroup") {
            NavigationLink { PollGroups() } label: { Label("投票组", systemImage: "rectangle.stack") }
          }
          if canStart {
            Button { creating = true } label: { Label("发起投票", systemImage: "plus") }
          }
        }.sheet(isPresented: $creating) { NewGlobalPoll { revision += 1 } }
          .task(id: canStart) {
            guard startComposing, !offeredComposer, canStart else { return }
            offeredComposer = true
            creating = true
          }
      }
    }.navigationTitle(id == nil ? "投票大厅" : "投票")
  }
  private var canStart: Bool { account.permissions.flag("globalPollsEnabled") && account.permissions.flag("canStartGlobalPolls") }
  private func load(_ id: String) async {
    error = ""
    do {
      let doc = try await Document(account.client.fetch("api/polls/" + id, ["include": "options,myVotes"]))
      let data = doc.raw.obj("data")
      guard data.identifier == id else { throw TeaError("找不到投票") }
      selected = Poll(data, doc)
    } catch { self.error = error.localizedDescription }
  }
}

struct NewGlobalPoll: View {
  var group: String? = nil
  let created: () -> Void
  @EnvironmentObject private var account: Account
  @Environment(\.dismiss) private var dismiss
  @StateObject private var operation = OperationState()
  @State private var draft: PollDraft?
  @State private var editing = false
  var body: some View {
    NavigationStack {
      Form {
        Button(draft?.question ?? "填写投票内容") { editing = true }
        if let draft {
          Section("选项") {
            ForEach(draft.options, id: \.self) { Text($0) }
          }
          Button(group == nil ? "发布全站投票" : "发布组内投票") { save(draft, asDraft: false) }
          Button("保存为草稿") { save(draft, asDraft: true) }
        }
      }.navigationTitle(group == nil ? "发起全站投票" : "发起组内投票")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        .sheet(isPresented: $editing) {
          PollEditor(poll: $draft, limit: max(2, account.permissions["pollMaxOptions"] as? Int ?? 10))
        }.working(operation)
    }
    #if os(macOS)
    .frame(minWidth: 440, minHeight: 360)
    #endif
  }
  private func save(_ draft: PollDraft, asDraft: Bool) {
    operation.run {
      _ = try await account.client.fetch("api/polls", body: draft.payload(group: group, asDraft: asDraft))
      created()
      dismiss()
    }
  }

}
