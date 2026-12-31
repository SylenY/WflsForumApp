import SwiftUI

enum MessagePane { case dialogs, notifications }

struct MessageCenter: View {
  @Binding var pane: MessagePane
  @EnvironmentObject private var account: Account
  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        Picker("消息类型", selection: $pane) {
          Text("私信").tag(MessagePane.dialogs)
          Text("通知").tag(MessagePane.notifications)
        }.pickerStyle(.segmented).frame(maxWidth: 460).padding(.horizontal).padding(.vertical, 8)
        if account.member != nil {
          if pane == .dialogs { Dialogs() } else { Inbox() }
        } else if account.busy {
          ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          ContentUnavailableView {
            Label("登录后查看消息", systemImage: "bubble.left.and.bubble.right")
          } actions: {
            Button("登录茶馆") { account.loginSheet = true }.buttonStyle(.borderedProminent)
          }
        }
      }.navigationTitle("消息")
        #if os(iOS)
          .navigationBarTitleDisplayMode(.inline)
        #endif
    }
  }
}

struct MessageRoom: View {
  let title: String
  var recipient: String? = nil, dialog: String? = nil, canSend = true
  @EnvironmentObject private var realtime: Realtime
  @EnvironmentObject private var account: Account
  @Environment(\.scenePhase) private var phase
  @StateObject private var op = OperationState()
  @State private var created: String?
  @State private var draft = ""
  @State private var composing = false
  @State private var revision = 0
  @State private var deleting: String?
  @State private var timeline = DialogTimeline()
  @State private var loading = false
  @State private var failure = ""
  @State private var retryOlder = false
  @State private var request = UUID()
  @State private var sendAllowed: Bool?
  @State private var atBottom = true
  @State private var unread = false
  @State private var jump = 0
  #if os(iOS)
    @State private var focused = false
  #else
    @FocusState private var focused: Bool
  #endif
  private var current: String? { created ?? dialog }
  private var key: String {
    "\(current ?? "")|\(revision)|\(realtime.messages)|\(phase == .active)"
  }
  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(spacing: 14) {
          if let current {
            if timeline.next != nil {
              Button("查看更早的消息") {
                Task { await load(current, older: true) }
              }.disabled(loading)
            }
            if loading && timeline.rows.isEmpty { ProgressView() }
            if !loading && failure.isEmpty && timeline.rows.isEmpty {
              Text("暂无消息").foregroundStyle(.secondary)
            }
            ForEach(timeline.rows) { message in
              let mine = message.senderID == account.member?.id
              DirectBubble(message: message, mine: mine, me: account.member) {
                deleting = message.id
              }
            }
            if realtime.typing["dialog:" + current] != nil {
              Label("对方正在输入…", systemImage: "ellipsis.bubble").font(.caption).foregroundStyle(
                .secondary)
            }
          } else {
            Label("给\(title)发私信", systemImage: "bubble.left").foregroundStyle(.secondary)
          }
          Color.clear.frame(height: 1).id("end")
            .onAppear {
              atBottom = true
              unread = false
            }
            .onDisappear { atBottom = false }
        }.padding(.horizontal).padding(.top, 12).frame(maxWidth: 760).frame(maxWidth: .infinity)
      }.defaultScrollAnchor(.bottom).scrollDismissesKeyboard(.interactively)
        .background(Color.wash).onTapGesture { focused = false }
        .onChange(of: jump) { proxy.scrollTo("end", anchor: .bottom) }
        .onChange(of: focused) { if focused { jump += 1 } }
        .safeAreaInset(edge: .bottom, spacing: 0) {
          VStack(spacing: 0) {
            if unread { Button("查看新消息", systemImage: "arrow.down") { jump += 1 }.padding(8) }
            if !failure.isEmpty {
              Retry(message: failure) {
                if let current { Task { await load(current, older: retryOlder) } }
              }
            }
            if sendAllowed ?? canSend {
              composer
            } else {
              Text("当前会话仅可查看").foregroundStyle(.secondary).padding()
            }
          }.frame(maxWidth: .infinity).background(.regularMaterial)
        }
    }.navigationTitle(title)
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .tabBar)
      #endif
      .toolbar {
        if current != nil {
          Button("刷新", systemImage: "arrow.clockwise") { revision += 1 }.disabled(loading)
        }
      }
      .task(id: current) { if let current { realtime.watch("dialog:" + current, named: true) } }
      .task(id: key) { if let current, phase == .active { await load(current) } }
      .onDisappear { if let current { realtime.unwatch("dialog:" + current) } }
      .alert(
        "永久删除这条私信？",
        isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
        presenting: deleting
      ) { id in
        Button("取消", role: .cancel) {}
        Button("删除", role: .destructive) {
          op.run {
            _ = try await account.client.fetch("api/dialog-messages/" + id, method: "DELETE")
            timeline.remove(id)
            revision += 1
          }
        }
      }.working(op)
  }

  private var composer: some View {
    HStack(alignment: .bottom, spacing: 8) {
      Group {
        #if os(iOS)
          QuestionField(draft: $draft, composing: $composing, focus: $focused, lines: 5, label: "私信内容")
            .overlay(alignment: .topLeading) {
              if draft.isEmpty { Text("私信内容").foregroundStyle(.tertiary).allowsHitTesting(false) }
            }
        #else
          TextField("私信内容", text: $draft, axis: .vertical).lineLimit(1...5).focused($focused)
            .textFieldStyle(.plain)
        #endif
      }.padding(.horizontal, 14).padding(.vertical, 10)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 18))
        .onChange(of: draft) {
          if focused, !draft.isEmpty, let current { realtime.typed(in: "dialog:" + current) }
        }
      #if os(iOS)
        if focused { HideKeyboard { focused = false }.labelStyle(.iconOnly).frame(minHeight: 44) }
      #endif
      Button(action: send) {
        Image(systemName: "arrow.up.circle.fill").font(.system(size: 32)).frame(
          width: 44, height: 44)
      }.buttonStyle(.borderless).accessibilityLabel("发送").keyboardShortcut(
        .return, modifiers: .command
      )
      .disabled(composing || draft.clean.isEmpty || op.busy)
    }.frame(maxWidth: 760).padding(.horizontal, 12).padding(.vertical, 8)
  }

  private func load(_ id: String, older: Bool = false) async {
    let token = UUID()
    request = token
    loading = true
    failure = ""
    let client = account.client
    defer { if token == request { loading = false } }
    do {
      var query = ["filter[dialog]": id, "sort": "-number", "include": "user"]
      if older { query.merge(timeline.next ?? [:]) { _, new in new } }
      let doc = try await Document(client.fetch("api/dialog-messages", query))
      guard request == token, client === account.client, !Task.isCancelled else { return }
      let last = timeline.rows.last?.id
      timeline.merge(doc, older: older)
      guard !older else { return }
      if last != timeline.rows.last?.id {
        if atBottom || last == nil || timeline.rows.last?.senderID == account.member?.id {
          jump += 1
        } else {
          unread = true
        }
      }
      let info = try await client.fetch("api/dialogs/" + id, ["include": "users"]).obj("data").attrs
      guard request == token, client === account.client, !Task.isCancelled else { return }
      sendAllowed = info["canSendMessage"] as? Bool
      if let last = timeline.rows.last, let messageID = Int(last.id),
        (info["unreadCount"] as? Int ?? 0) > 0
      {
        try await client.patch("dialogs", id, ["lastReadMessageId": messageID])
      }
    } catch {
      if request == token && !Task.isCancelled {
        retryOlder = older
        failure = error.localizedDescription
      }
    }
  }

  private func send() {
    let text = draft.clean
    guard !text.isEmpty else { return }
    op.run {
      var attrs: JSON = ["content": text]
      var data: JSON = ["type": "dialog-messages"]
      if let current {
        data["relationships"] = ["dialog": ["data": ["type": "dialogs", "id": current]]]
      } else if let recipient {
        attrs["users"] = [["id": recipient]]
      }
      data["attributes"] = attrs
      let response = try await account.client.fetch(
        "api/dialog-messages", ["include": "dialog"], body: ["data": data])
      if draft.clean == text { draft = "" }
      let id = response.obj("data").relation("dialog").obj("data").identifier
      if !id.isEmpty { created = id }
      jump += 1
      revision += 1
    }
  }
}

private struct DirectBubble: View {
  let message: DirectMessage, mine: Bool, me: Member?
  let remove: () -> Void
  var body: some View {
    HStack(alignment: .top, spacing: 9) {
      if mine { Spacer(minLength: 40) } else { Avatar(member: message.sender, size: 35) }
      VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
        if !mine { Text(message.sender?.name ?? "茶友").font(.caption).foregroundStyle(.secondary) }
        Text(verbatim: message.text).lineSpacing(3).textSelection(.enabled)
          .padding(.vertical, 10).padding(.horizontal, 13)
          .foregroundStyle(mine ? Color.white : Color.primary)
          .background(
            mine ? Color(red: 0.02, green: 0.40, blue: 0.42) : Color.paper,
            in: UnevenRoundedRectangle(
              topLeadingRadius: mine ? 16 : 4, bottomLeadingRadius: 16,
              bottomTrailingRadius: 16, topTrailingRadius: mine ? 4 : 16)
          )
          .contextMenu {
            if message.canDelete {
              Button("删除私信", systemImage: "trash", role: .destructive, action: remove)
            }
          }
        HStack(spacing: 6) {
          if let date = message.date {
            Text(
              date.formatted(
                date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated,
                time: .shortened))
          }
          if message.canDelete {
            Menu {
              Button("删除私信", role: .destructive, action: remove)
            } label: {
              Image(systemName: "ellipsis").padding(.horizontal, 6).frame(minHeight: 22)
            }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("私信操作")
          }
        }.font(.caption2).foregroundStyle(.secondary)
      }
      if mine { Avatar(member: me, size: 35) } else { Spacer(minLength: 40) }
    }
  }
}
