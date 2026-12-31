import SwiftUI

struct TopicMenu: View {
  @Binding var topic: Topic
  @EnvironmentObject var account: Account
  @Environment(\.dismiss) var dismiss
  @StateObject private var op = OperationState()
  @State private var renaming = false
  @State private var seo = false
  @State private var tagging = false
  @State private var title = ""
  @State private var deleting = false
  @State private var hiding = false
  var c: TopicControls { topic.controls }
  var body: some View {
    Menu {
      Button(c.subscription == "follow" ? "取消关注" : "关注讨论") { subscribe("follow") }
      Button(c.subscription == "ignore" ? "取消忽略" : "忽略讨论") { subscribe("ignore") }
      if c.last > 0 { Button("标记为已读") { save(["lastReadPostNumber": c.last]) } }
      Divider()
      if account.permissions.flag("canConfigureSeo") {
        Button("页面元数据") { seo = true }
      }
      if c.allowed.contains("canTag") { Button("修改标签") { tagging = true } }
      if c.allowed.contains("canRename") {
        Button("修改标题") {
          title = topic.title
          renaming = true
        }
      }
      if c.allowed.contains("canLock") {
        Button(topic.locked ? "解锁讨论" : "锁定讨论") { save(["isLocked": !topic.locked]) }
      }
      if c.allowed.contains("canSticky") {
        if topic.pinned { Button("取消置顶") { save(["isSticky": false]) } }
        if !topic.pinned || c.scope != "tag" {
          Button("板块置顶") { save(["isSticky": true, "stickyScope": "tag"]) }
        }
        if !topic.pinned || c.scope != "global" {
          Button("全站置顶") { save(["isSticky": true, "stickyScope": "global"]) }
        }
      }
      if c.allowed.contains("canHide") {
        Button(c.hidden ? "恢复讨论" : "隐藏讨论") {
          if c.hidden { save(["isHidden": false]) } else { hiding = true }
        }
      }
      if c.allowed.contains("canDelete") {
        Button("永久删除讨论", role: .destructive) { deleting = true }
      }
    } label: {
      Label("讨论操作", systemImage: "ellipsis.circle").labelStyle(.iconOnly).frame(
        minWidth: 44, minHeight: 44)
    }.fixedSize()
      .sheet(isPresented: $tagging) { TopicTagEditor(topic: $topic) }
      .sheet(isPresented: $seo) {
        NavigationStack {
          NativeSEOMetadata(resourceID: "discussions-" + topic.id)
            .toolbar { Button("关闭") { seo = false } }
        }
        #if os(macOS)
          .frame(minWidth: 520, minHeight: 580)
        #endif
      }
      .alert("修改标题", isPresented: $renaming) {
        TextField("标题", text: $title)
        Button("取消", role: .cancel) {}
        Button("保存") { save(["title": title.clean]) }.disabled(
          !(3...80).contains(title.clean.count))
      }
      .alert("隐藏这篇讨论？", isPresented: $hiding) {
        Button("取消", role: .cancel) {}
        Button("隐藏", role: .destructive) { save(["isHidden": true]) }
      }
      .alert("永久删除讨论及其全部回复？此操作无法撤销。", isPresented: $deleting) {
        Button("取消", role: .cancel) {}
        Button("永久删除", role: .destructive) {
          op.run {
            _ = try await account.client.fetch("api/discussions/" + topic.id, method: "DELETE")
            #if os(iOS)
              dismiss()
            #endif
            account.revision += 1
          }
        }
      }.working(op)
  }
  func subscribe(_ value: String) {
    let new: Any = c.subscription == value ? NSNull() : value as Any
    save(["subscription": new])
  }
  func save(_ attrs: JSON) {
    op.run {
      let response = try await account.client.patch("discussions", topic.id, attrs)
      account.revision += 1
      if let next = try await Document(
        account.client.fetch("api/discussions/" + topic.id, ["include": "user,tags"])
      ).topics.first {
        topic = next
      } else if let next = Document(response).topics.first {
        topic = next
      }
    }
  }
}
struct PostActions: View {
  let post: Post, topic: Topic, update: (Post?) -> Void
  @EnvironmentObject var account: Account
  @StateObject private var op = OperationState()
  @State private var editing = false
  @State private var quoting = false
  @State private var deleting = false
  @State private var hiding = false
  @State private var reporting = false
  @State private var reported = false
  var a: JSON { post.attrs }
  var liked: Bool { post.likedBy.contains(account.member?.id ?? "") }
  var body: some View {
    HStack(spacing: 10) {
      if a.flag("canLike") || post.likes > 0 {
        Button {
          change(["isLiked": !liked])
        } label: {
          Label(String(post.likes), systemImage: liked ? "heart.fill" : "heart").frame(
            minHeight: 42)
        }.disabled(!a.flag("canLike")).accessibilityLabel(
          (liked ? "取消赞，" : "点赞，") + String(post.likes))
      }
      if a.flag("canVote") {
        vote("up", a.flag("hasUpvoted"))
        if a.flag("canSeeVotes") { Text(a.string("votes")).monospacedDigit() }
        if !account.permissions.flag("fof-gamification.upVotesOnly") {
          vote("down", a.flag("hasDownvoted"))
        }
      } else if a.flag("canSeeVotes") {
        Label(a.string("votes"), systemImage: "arrow.up.arrow.down")
      }
      Spacer()
      if account.member != nil && topic.canReply {
        Button {
          quoting = true
        } label: {
          Label("引用回复", systemImage: "quote.bubble").labelStyle(.iconOnly).frame(
            width: 40, height: 44)
        }
      }
      Menu {
        ShareLink(item: topic.link.appendingPathComponent(post.number)) {
          Label("分享楼层", systemImage: "square.and.arrow.up")
        }
        if a.flag("canEdit") && a["content"] is String { Button("编辑内容") { editing = true } }
        if a.flag("canFlag") {
          Button(reported ? "已举报" : "举报") { reporting = true }.disabled(reported)
        }
        if a.flag("canApprove") && a["isApproved"] as? Bool == false {
          Button("审核通过") { change(["isApproved": true]) }
        }
        if post.number != "1" {
          if a.flag("canHide") {
            Button(a.flag("isHidden") ? "恢复回复" : "隐藏回复") {
              if a.flag("isHidden") { change(["isHidden": false]) } else { hiding = true }
            }
          }
          if a.flag("canDelete") { Button("永久删除回复", role: .destructive) { deleting = true } }
        }
      } label: {
        Label("楼层操作", systemImage: "ellipsis").labelStyle(.iconOnly).frame(
          minWidth: 36, minHeight: 44)
      }.fixedSize()
    }.buttonStyle(.borderless).font(.subheadline)
      .sheet(isPresented: $editing) { Compose(topic: topic, preferred: nil, editing: post) }
      .sheet(isPresented: $quoting) { Compose(topic: topic, preferred: nil, quote: post) }
      .sheet(isPresented: $reporting) { Report(post: post, reported: $reported) }
      .alert("隐藏这条回复？", isPresented: $hiding) {
        Button("取消", role: .cancel) {}
        Button("隐藏", role: .destructive) { change(["isHidden": true]) }
      }
      .alert("永久删除这条回复？此操作无法撤销。", isPresented: $deleting) {
        Button("取消", role: .cancel) {}
        Button("永久删除", role: .destructive) {
          op.run {
            _ = try await account.client.fetch("api/posts/" + post.id, method: "DELETE")
            update(nil)
            account.revision += 1
          }
        }
      }.working(op)
  }
  func vote(_ value: String, _ active: Bool) -> some View {
    Button {
      let next: Any = active ? NSNull() : value as Any
      change(["vote": next])
    } label: {
      Image(systemName: "arrow." + value + ".circle" + (active ? ".fill" : "")).frame(
        minWidth: 32, minHeight: 44)
    }.accessibilityLabel((active ? "取消" : "") + (value == "up" ? "赞同" : "反对"))
  }
  func change(_ attrs: JSON) {
    op.run {
      try await account.client.patch("posts", post.id, attrs)
      let doc = try await Document(
        account.client.fetch(
          "api/posts/" + post.id, ["include": "user,likes,polls.options,polls.myVotes"]))
      let data = doc.raw.obj("data")
      guard data.identifier == post.id else { throw TeaError("已提交，请刷新帖子确认结果") }
      update(
        Post(data, author: doc.user(data), polls: doc.related(data, "polls").map { Poll($0, doc) }))
    }
  }
}
struct Report: View {
  let post: Post
  @Binding var reported: Bool
  @EnvironmentObject var account: Account
  @Environment(\.dismiss) var dismiss
  @StateObject private var op = OperationState()
  @State private var reason = "off_topic"
  @State private var details = ""
  var body: some View {
    NavigationStack {
      Form {
        Picker("原因", selection: $reason) {
          Text("偏离话题").tag("off_topic")
          Text("内容不当").tag("inappropriate")
          Text("垃圾信息").tag("spam")
          Text("其他").tag("other")
        }
        TextField("补充说明", text: $details, axis: .vertical).lineLimit(3...8)
      }.inputForm().navigationTitle("举报 #\(post.number)").toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("提交") {
            op.run {
              let value: Any = reason == "other" ? NSNull() : reason as Any
              let row: JSON = [
                "type": "flags", "attributes": ["reason": value, "reasonDetail": details.clean],
                "relationships": ["post": ["data": ["type": "posts", "id": post.id]]],
              ]
              _ = try await account.client.fetch("api/flags", body: ["data": row])
              reported = true
              dismiss()
            }
          }.disabled(reason == "other" && details.clean.isEmpty)
        }
      }
    }.working(op).interactiveDismissDisabled(op.busy)
      #if os(macOS)
        .frame(width: 450, height: 320)
      #endif
  }
}
struct PollPanel: View {
  @EnvironmentObject var account: Account
  @StateObject private var op = OperationState()
  @State private var poll: Poll
  @State private var selected: Set<String>
  @State private var editing: PollDraft?
  @State private var showEditor = false
  @State private var showVoters = false
  @State private var showSchedule = false
  @State private var showGroups = false
  @State private var schedule = Date().addingTimeInterval(3600)
  @State private var confirmation: String?
  @State private var deleted = false
  init(poll: Poll) {
    _poll = State(initialValue: poll)
    _selected = State(initialValue: poll.selected)
  }
  var a: JSON { poll.attributes }
  var canVote: Bool {
    !a.flag("hasEnded") && a.flag("canVote") && (poll.selected.isEmpty || a.flag("canChangeVote"))
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if deleted { Label("投票已删除", systemImage: "trash") }
      else {
      HStack {
        Text(a.string("question")).font(.headline)
        Spacer()
        actions
      }
      if let cover = a.string("imageUrl").secureURL { NativePhoto(url: cover).accessibilityLabel(a.string("imageAlt").isEmpty ? "投票封面" : a.string("imageAlt")) }
      if a.flag("isDraft") {
        if let due = a.string("scheduledPublishAt").isoDate { LabeledContent("计划发布", value: due.formatted()) }
        else { Label("草稿", systemImage: "doc.text").font(.caption) }
        if !a.string("scheduledPublishError").isEmpty { Text(a.string("scheduledPublishError")).foregroundStyle(.red).font(.caption) }
      }
      if !a.string("subtitle").isEmpty { Text(a.string("subtitle")) }
      Text(
        a.flag("hasEnded")
          ? "投票已结束" : (a.flag("publicPoll") ? "公开投票" : "匿名投票") + " · 最多选 \(poll.maximum) 项"
      ).font(.caption).foregroundStyle(.secondary)
      ForEach(poll.options, id: \.identifier) { row in
        Button {
          toggle(row.identifier)
        } label: {
          HStack {
            Image(
              systemName: selected.contains(row.identifier) ? "checkmark.circle.fill" : "circle")
            if let url = row.attrs.string("imageUrl").secureURL {
              AsyncImage(url: url) {
                $0.resizable().scaledToFit()
              } placeholder: {
                ProgressView()
              }.frame(width: 56, height: 56)
            }
            Text(row.attrs.string("answer"))
            Spacer()
            if !row.attrs.string("voteCount").isEmpty { Text(row.attrs.string("voteCount") + " 票") }
          }.padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(
          !canVote
            || (!selected.contains(row.identifier) && poll.maximum > 1
              && selected.count >= poll.maximum)
        )
      }
      if canVote {
        Button(selected.isEmpty && !poll.selected.isEmpty ? "撤回投票" : "提交投票") {
          op.run {
            let doc = try await Document(
              account.client.fetch(
                "api/polls/" + poll.id + "/votes", body: ["data": ["optionIds": Array(selected)]],
                method: "PATCH"))
            guard doc.raw.obj("data").identifier == poll.id else { throw TeaError("请刷新查看投票结果") }
            poll = Poll(doc.raw.obj("data"), doc)
            selected = poll.selected
          }
        }.disabled(selected == poll.selected).buttonStyle(.bordered)
      }
      }
    }.padding().background(Color.wash, in: RoundedRectangle(cornerRadius: 15)).working(op)
      .sheet(isPresented: $showEditor) {
        PollEditor(poll: $editing, limit: max(poll.options.count, 2, account.permissions["pollMaxOptions"] as? Int ?? 10)) { updated in
          let json = try await account.client.patch("polls", poll.id, updated.attrs)
          try apply(json)
        }
      }
      .sheet(isPresented: $showVoters) { PollVoterSheet(id: poll.id) }
      .sheet(isPresented: $showGroups) {
        PollMoveSheet { group in
          let json = try await account.client.patch("polls", poll.id, [:], relationships: PollDraft.groupRelationship(group))
          try apply(json)
        }
      }
      .sheet(isPresented: $showSchedule) {
        NavigationStack {
          Form { DatePicker("发布时间", selection: $schedule, in: Date()...) }.formStyle(.grouped)
            .navigationTitle("定时发布")
            .toolbar {
              ToolbarItem(placement: .cancellationAction) { Button("取消") { showSchedule = false } }
              ToolbarItem(placement: .confirmationAction) {
                Button("保存") { op.run { try await changeState("publish", ["scheduledFor": schedule.ISO8601Format()]); showSchedule = false } }
                  .disabled(op.busy || schedule <= Date() || (a.string("endDate").isoDate.map { schedule >= $0 } ?? false))
              }
            }.working(op)
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 220)
        #endif
      }
      .confirmationDialog(confirmation == "delete" ? "永久删除此投票？" : "将此投票撤回为草稿？", isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }), titleVisibility: .visible) {
        if let intent = confirmation {
          Button(intent == "delete" ? "永久删除" : "撤回发布", role: .destructive) {
            op.run {
              if intent == "delete" {
                _ = try await account.client.fetch("api/polls/" + poll.id, method: "DELETE")
                deleted = true
              } else { try await changeState("unpublish") }
            }
          }
        }
      }
  }
  @ViewBuilder private var actions: some View {
    if ["canEdit", "canDelete", "canSeeVoters", "canPublish", "canUnpublish"].contains(where: { a.flag($0) }) {
      Menu {
        if a.flag("canEdit") {
          Button("编辑投票") { editing = PollDraft(poll); showEditor = true }
          if a.flag("isGlobal") && (account.permissions.flag("canViewPollGroups") || account.permissions.flag("canStartPollGroup")) {
            Button("移动到投票组") { showGroups = true }
          }
        }
        if a.flag("canSeeVoters") { Button("查看投票人") { showVoters = true } }
        if a.flag("canPublish") {
          Button("立即发布") { op.run { try await changeState("publish") } }
          Button("安排发布时间") { schedule = a.string("scheduledPublishAt").isoDate ?? Date().addingTimeInterval(3600); showSchedule = true }
          if a.string("scheduledPublishAt").isoDate != nil {
            Button("取消定时发布") { op.run { try await changeState("publish", ["scheduledFor": NSNull()]) } }
          }
        }
        if a.flag("canUnpublish") { Button("撤回发布") { confirmation = "unpublish" } }
        if a.flag("canDelete") { Button("删除投票", role: .destructive) { confirmation = "delete" } }
      } label: { Label("投票操作", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
    }
  }
  private func apply(_ json: JSON) throws {
    let row = json.obj("data")
    guard row.identifier == poll.id else { throw TeaError("请刷新查看投票") }
    poll = Poll(row, Document(json))
    selected = poll.selected
  }
  private func changeState(_ action: String, _ attrs: JSON = [:]) async throws {
    let result = try await account.client.fetch("api/polls/\(poll.id)/\(action)", body: ["data": ["attributes": attrs]])
    try apply(result)
  }
  func toggle(_ id: String) {
    if selected.contains(id) {
      selected.remove(id)
    } else if poll.maximum == 1 {
      selected = [id]
    } else if selected.count < poll.maximum {
      selected.insert(id)
    }
  }
}
