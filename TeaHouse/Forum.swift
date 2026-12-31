import SwiftUI

func timestamp(_ raw: String) -> String {
  guard
    let d = (try? Date(raw, strategy: .iso8601))
      ?? (try? Date(raw, strategy: .iso8601.time(includingFractionalSeconds: true)))
  else { return "" }
  let s = max(0, Int(-d.timeIntervalSinceNow))
  if s < 60 { return "刚刚" }
  if s < 3600 { return "\(s/60) 分钟前" }
  if s < 86400 { return "\(s/3600) 小时前" }
  return d.formatted(.dateTime.month(.defaultDigits).day())
}
struct Feed: View {
  @EnvironmentObject var account: Account
  @Binding var board: Board?
  @EnvironmentObject private var realtime: Realtime
  @State private var liveActivity = false
  @State private var sort = ""
  @Binding var following: Bool
  @State private var search = ""
  @State private var failure = ""
  @State private var page = FeedPage()
  @State private var visibleKey: FeedKey?
  @State private var retryReset = true
  private var topics: [Topic] { page.topics }
  @State private var selection: Topic?
  @State private var loading = true
  @State private var generation = UUID()
  @FocusState private var focused: Bool
  private var queryID: FeedKey {
    FeedKey(session: account.epoch, revision: account.revision, board: board?.slug ?? "",
            search: search.clean, sort: sort, following: following)
  }
  var body: some View {
    NavigationStack {
      #if os(macOS)
        HSplitView {
          column.frame(minWidth: 305, idealWidth: 378, maxWidth: 480)
          if let selection {
            ThreadView(topic: selection).id(selection.id).frame(minWidth: 370)
          } else {
            ContentUnavailableView(
              "选一篇帖子", systemImage: "text.bubble", description: Text("在左侧打开感兴趣的讨论")
            ).frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        }.navigationTitle(board?.name ?? "武外茶馆")
      #else
        column.navigationTitle("武外茶馆").navigationBarTitleDisplayMode(.inline)
          .toolbar {
            ToolbarItem(placement: .topBarLeading) {
              if focused {
                HideKeyboard { focused = false }
              } else {
                Image(systemName: "cup.and.saucer.fill").foregroundStyle(Color.ink)
                  .accessibilityHidden(true)
              }
            }
            ToolbarItem(placement: .topBarTrailing) {
              Button {
                focused = false
                account.compose()
              } label: {
                Label("发帖", systemImage: "square.and.pencil")
              }.disabled(account.busy)
            }
          }.navigationDestination(item: $selection) { ThreadView(topic: $0) }
      #endif
    }.task(id: queryID) {
      let key = queryID
      generation = UUID()
      failure = ""
      if visibleKey != key {
        visibleKey = key
        page = account.feedCache[key] ?? FeedPage()
        #if os(macOS)
          selection = topics.first
        #endif
      }
      if page.isFresh() { loading = false; return }
      loading = true
      if !key.search.isEmpty {
        do { try await Task.sleep(for: .milliseconds(340)) } catch { return }
      }
      guard !Task.isCancelled, key == queryID else { return }
      await load(reset: true, automatic: true)
    }.onChange(of: realtime.activity) { liveActivity = true }
      .onDisappear { focused = false }.onChange(of: board) {
      selection = nil
      search = ""
    }
  }
  var column: some View {
    VStack(spacing: 0) {
      if liveActivity {
        Button("查看最新讨论动态", systemImage: "arrow.clockwise") { Task { await load(reset: true) } }
          .buttonStyle(.borderless).padding(.top, 8)
      }
      HStack {
        Menu {
          Picker("排序", selection: $sort) {
            Text("默认排序").tag("")
            Text("最近活跃").tag("-lastPostedAt")
            Text("最新发布").tag("-createdAt")
            Text("最早发布").tag("createdAt")
            Text("回复最多").tag("-commentCount")
          }
          if account.member != nil { Toggle("仅看关注", isOn: $following) }
          #if os(iOS)
            Divider()
            Button("刷新帖子", systemImage: "arrow.clockwise") { Task { await load(reset: true) } }
              .disabled(loading)
          #endif
        } label: {
          Label(
            "排序和筛选",
            systemImage: following || !sort.isEmpty
              ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
          ).labelStyle(.iconOnly).frame(minWidth: 32, minHeight: 36)
        }.menuStyle(.borderlessButton).fixedSize()
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
        TextField("搜索帖子", text: $search).textFieldStyle(.plain).autocorrectionDisabled().focused(
          $focused
        ).submitLabel(
          .search
        ).onSubmit { focused = false }
        if !search.isEmpty {
          Button {
            search = ""
            focused = false
          } label: {
            Image(systemName: "xmark.circle.fill")
              #if os(iOS)
                .frame(width: 44, height: 44).contentShape(Rectangle())
              #endif
          }.buttonStyle(.plain).accessibilityLabel("清空搜索")
        }
        #if os(macOS)
          Button {
            focused = true
          } label: {
            Text("⌘F").font(.caption.monospaced()).foregroundStyle(.secondary)
          }.buttonStyle(.plain).keyboardShortcut("f").help("搜索帖子")
        #endif
      }
      #if os(iOS)
        .frame(minHeight: 44).padding(.leading, 12)
      #else
        .padding(10)
      #endif
      .background(
        Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 12)
      ).padding(.horizontal, 16).padding(.vertical, 9)
      #if os(iOS)
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            pill(nil)
            ForEach(account.boards) { pill($0) }
          }.padding(.horizontal, 16)
        }.padding(.bottom, 4)
      #else
        HStack {
          Text(search.isEmpty ? "最近活跃" : "搜索结果").font(.headline)
          Spacer()
          Button {
            Task { await load(reset: true) }
          } label: {
            Image(systemName: "arrow.clockwise")
          }.buttonStyle(.plain).keyboardShortcut("r").help("刷新")
        }.padding(.horizontal).padding(.vertical, 8)
      #endif
      Divider()
      ScrollView {
        LazyVStack(spacing: 10) {
          if topics.isEmpty && !loading && failure.isEmpty {
            ContentUnavailableView(
              "没有找到帖子", systemImage: "text.magnifyingglass", description: Text("试试其他关键词或板块"))
          }
          ForEach(topics) { item in
            Button {
              focused = false
              selection = item
            } label: {
              HStack {
                TopicCard(topic: item, selected: selection?.id == item.id)
                if realtime.activeTopics.contains(item.id) {
                  Image(systemName: "ellipsis.bubble.fill").foregroundStyle(Color.ink).accessibilityLabel("有茶友正在输入")
                }
              }
            }.buttonStyle(.plain)
          }
          if loading {
            ProgressView().padding()
          } else if !failure.isEmpty {
            Retry(message: failure) { Task { await load(reset: retryReset) } }
          } else if page.more {
            Button("加载更多帖子") { Task { await load(reset: false) } }.padding()
          }
        }.frame(maxWidth: 760).padding(12).frame(maxWidth: .infinity)
      }.scrollDismissesKeyboard(.immediately).scrollBounceBehavior(.always, axes: .vertical)
        .refreshable { await load(reset: true) }.id(queryID)
        .background(Color.wash)
    }
  }
  func pill(_ b: Board?) -> some View {
    Button {
      focused = false
      board = b
    } label: {
      Text(b?.name ?? "全部").font(.subheadline.weight(.medium)).padding(.horizontal, 14).padding(
        .vertical, 8
      ).foregroundStyle(board == b ? Color.white : Color.primary).background(
        board == b ? Color.jade : Color.secondary.opacity(0.1), in: Capsule()
      ).frame(minHeight: 44).contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityAddTraits(board == b ? .isSelected : [])
  }
  func load(reset: Bool, automatic: Bool = false) async {
    guard account.initialAccountResolved, reset || !loading else { return }
    let token = UUID()
    let q = queryID
    generation = token
    loading = true
    failure = ""
    let client = account.client
    retryReset = reset
    defer { if generation == token { loading = false } }
    do {
      var result = page
      if reset {
        result = try await account.firstPage(q, board: board, refresh: !automatic)
      } else {
        let doc = try await client.topics(
          board: board, search: q.search, offset: page.offset, sort: q.sort, following: q.following)
        result.apply(doc, reset: false)
      }
      guard token == generation, q == queryID, client === account.client, !Task.isCancelled else { return }
      page = result
      account.feedCache[q] = result
      if reset { liveActivity = false }
      #if os(macOS)
        if reset {
          let previous = selection?.id
          selection = topics.first { $0.id == previous } ?? topics.first
        }
      #endif
    } catch { if generation == token && !Task.isCancelled { failure = error.localizedDescription } }
  }
}
struct TopicCard: View {
  let topic: Topic, selected: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 7) {
        Avatar(member: topic.author, size: 26)
        Text(topic.author?.name ?? "茶友").lineLimit(1).font(.subheadline.weight(.medium))
        Spacer()
        Text(timestamp(topic.time)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
      HStack(alignment: .firstTextBaseline, spacing: 5) {
        if topic.pinned {
          Image(systemName: "pin.fill").font(.caption).foregroundStyle(.orange).accessibilityLabel(
            "置顶")
        }
        if topic.locked { Image(systemName: "lock.fill").font(.caption).accessibilityLabel("已锁定") }
        Text(topic.title).font(.headline).lineLimit(3).multilineTextAlignment(.leading)
      }
      if !topic.excerpt.isEmpty {
        Text(topic.excerpt).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(
          .leading
        ).lineLimit(2).lineSpacing(3)
      }
      HStack {
        ForEach(topic.boards.prefix(2)) { b in
          Text(b.name).lineLimit(1).font(.caption.weight(.medium)).foregroundStyle(Color.ink)
            .padding(
              .horizontal, 9
            ).padding(.vertical, 4).background(Color.jade.opacity(0.10), in: Capsule())
        }
        Spacer()
        Label("\(topic.comments)", systemImage: "bubble.left").accessibilityLabel(
          "\(topic.comments) 条回复"
        ).fixedSize().font(.caption).foregroundStyle(
          .secondary)
      }
    }.padding(15).background(Color.paper, in: RoundedRectangle(cornerRadius: 17))
      .overlay(
        RoundedRectangle(cornerRadius: 17).stroke(selected ? Color.jade : .clear, lineWidth: 1.5)
      ).contentShape(Rectangle())
  }
}
struct ThreadView: View {
  @State private var topic: Topic
  private let near: Int?
  @State private var target = ""
  init(topic: Topic, near: Int? = nil) {
    _topic = State(initialValue: topic)
    self.near = near
  }
  @EnvironmentObject var account: Account
  @EnvironmentObject private var realtime: Realtime
  @State private var lastUpdate = 0
  @State private var items = [Post]()
  @State private var offset = 0
  @State private var loading = true
  @State private var more = false
  @State private var reply = false
  @State private var failure = ""
  @State private var generation = UUID()
  var body: some View {
    VStack(spacing: 0) {
      ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 18) {
          HStack {
            Text(topic.boards.map(\.name).joined(separator: " · ")).font(.subheadline.bold())
              .foregroundStyle(Color.ink)
            Spacer()
            if account.member != nil { TopicMenu(topic: $topic) }
            ShareLink(item: topic.link) {
              Image(systemName: "square.and.arrow.up")
                #if os(iOS)
                  .frame(width: 44, height: 44).contentShape(Rectangle())
                #endif
            }.buttonStyle(
              .plain
            ).accessibilityLabel("分享帖子")
          }
          Text(topic.title).font(.title2.bold()).textSelection(.enabled)
          ForEach(items) { p in
            Divider()
            PostView(post: p, topic: topic) { updated in
              guard let i = items.firstIndex(where: { $0.id == p.id }) else { return }
              if let updated {
                items[i] = updated
              } else {
                items.remove(at: i)
                offset = max(0, offset - 1)
              }
            }.id(p.number)
          }
          if loading {
            ProgressView().frame(maxWidth: .infinity)
          } else if !failure.isEmpty {
            Retry(message: failure) { Task { await load(offset == 0) } }
          } else if more {
            Button("加载更多回复") { Task { await load(false) } }.frame(maxWidth: .infinity)
          } else if items.isEmpty {
            Text("暂无可见内容").foregroundStyle(.secondary)
          }
        }.frame(maxWidth: 730, alignment: .leading).padding(22).frame(maxWidth: .infinity)
      }.refreshable { await load(true) }
      .onChange(of: target) { _, post in
        if !post.isEmpty { proxy.scrollTo(post, anchor: .top) }
      }
      }
      Divider()
      if let name = realtime.typing[topic.id] {
        Label((name.isEmpty ? "有茶友" : name) + "正在输入…", systemImage: "ellipsis.bubble").font(.caption).foregroundStyle(.secondary).padding(.top, 6)
      }
      if (realtime.topicUpdates[topic.id] ?? 0) > lastUpdate {
        Button("查看帖子更新") {
          Task { lastUpdate = realtime.topicUpdates[topic.id] ?? 0; await refreshTopic(); await load(true) }
        }.font(.footnote).padding(.top, 6)
      }
      Button {
        if account.member == nil { account.loginSheet = true } else { reply = true }
      } label: {
        Label(replyLabel, systemImage: topic.locked ? "lock" : "arrowshape.turn.up.left").frame(
          maxWidth: 520)
      }.disabled(account.member != nil && !topic.canReply).buttonStyle(.borderedProminent).tint(
        .jade
      ).controlSize(.large).padding()
    }.task(id: account.revision) {
      await refreshTopic()
      await load(true)
    }.onDisappear { realtime.unwatch(topic.id) }
      .sheet(isPresented: $reply) {
      Compose(topic: topic, preferred: nil)
    }
    #if os(iOS)
      .navigationTitle("帖子详情").navigationBarTitleDisplayMode(.inline)
    #endif
  }
  private func refreshTopic() async {
    if let latest = try? await Document(account.client.fetch("api/discussions/" + topic.id, ["include": "user,tags,firstPost"])).topics.first {
      guard !Task.isCancelled else { return }
      topic = latest
      if account.member != nil && (latest.canReply || latest.controls.allowed.contains("canViewWhoTypes")) {
        realtime.watch(latest.id, named: latest.controls.allowed.contains("canViewWhoTypes"))
      }
    }
  }
  var replyLabel: String {
    account.member == nil ? "登录后回复" : topic.canReply ? "写回复" : topic.locked ? "讨论已锁定" : "暂无回复权限"
  }
  func load(_ reset: Bool) async {
    guard reset || !loading else { return }
    loading = true
    failure = ""
    let token = UUID()
    generation = token
    if reset {
      items = []
      offset = 0
      more = false
    }
    defer { if generation == token { loading = false } }
    do {
      let doc = try await account.client.posts(topic.id, offset: offset, near: reset ? near : nil)
      guard generation == token else { return }
      let count = doc.raw.list("data").count
      if reset, near != nil, let next = doc.raw.obj("links").string("next").secureURL,
        let value = URLComponents(url: next, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "page[offset]" })?.value,
        let nextOffset = Int(value) { offset = nextOffset }
      else { offset += count }
      more = doc.more && count > 0
      var seen = Set(items.map(\.id))
      items += doc.posts.filter { seen.insert($0.id).inserted }
      if reset, let near, items.contains(where: { $0.number == String(near) }) {
        target = ""
        await Task.yield()
        if generation == token { target = String(near) }
      }
    } catch { if generation == token && !Task.isCancelled { failure = error.localizedDescription } }
  }
}
struct PostView: View {
  let post: Post
  let topic: Topic
  let update: (Post?) -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        if let author = post.author, (Int(author.id) ?? 0) > 0 {
          NavigationLink {
            PublicMember(member: author)
          } label: {
            Avatar(member: author)
          }.buttonStyle(.plain).accessibilityLabel("查看" + author.name + "的资料")
        } else {
          Avatar(member: post.author)
        }
        VStack(alignment: .leading) {
          Text(post.author?.name ?? "茶友").font(.subheadline.bold())
          Text(timestamp(post.time)).foregroundStyle(.secondary).font(.caption)
        }
        Spacer()
        Text("#\(post.number)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      }
      if post.attrs.flag("isHidden") { Label("已隐藏", systemImage: "eye.slash").font(.caption) }
      if post.attrs["isApproved"] as? Bool == false {
        Label("等待审核", systemImage: "clock").font(.caption)
      }
      if !post.body.isEmpty {
        Text(post.body).font(.body).lineSpacing(5).textSelection(.enabled).fixedSize(
          horizontal: false, vertical: true)
      }
      ForEach(Array(post.images.enumerated()), id: \.offset) { _, url in NativePhoto(url: url) }
      ForEach(post.links, id: \.self) { url in
        NativeLink(url) {
          Label(url.absoluteString, systemImage: "link").font(.footnote).lineLimit(2)
            .truncationMode(.middle)
        }
      }
      ForEach(post.polls) { poll in PollPanel(poll: poll) }
      PostActions(post: post, topic: topic, update: update)
    }
  }
}
