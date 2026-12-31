import SwiftUI
import UniformTypeIdentifiers

struct Compose: View {
  let topic: Topic?, preferred: Board?
  var editing: Post? = nil
  var quote: Post? = nil
  @State private var tags = Set<String>()
  @State private var poll: PollDraft?
  @State private var polling = false
  @State private var photos = false
  @State private var picking = false
  @State private var library = false
  @State private var mentions = false
  @State private var command: ComposerEdit?
  @State private var initialized = false
  @State private var initialText = ""
  @EnvironmentObject var account: Account
  @EnvironmentObject private var realtime: Realtime
  @Environment(\.dismiss) var dismiss
  @State private var title = ""
  @State private var text = ""
  @State private var boardID = ""
  @State private var notice = ""
  @State private var submitting = false
  @State private var confirm = false
  private enum Field { case title, content }
  #if os(iOS)
    @FocusState private var titleFocused: Bool
    @State private var bodyFocused = false
    @State private var composing = false
    private var field: Field? {
      get { bodyFocused ? .content : titleFocused ? .title : nil }
      nonmutating set {
        titleFocused = newValue == .title
        bodyFocused = newValue == .content
      }
    }
    @Environment(\.verticalSizeClass) private var verticalSize
    @Environment(\.dynamicTypeSize) private var textSize
    private var tight: Bool { verticalSize == .compact || textSize.isAccessibilitySize }
  #else
    @FocusState private var field: Field?
    private var composing: Bool { false }
    private var tight: Bool { false }
  #endif
  var choices: [Board] { account.boards.filter(\.canPost) }
  var anonymous: Bool {
    topic?.boards.contains { $0.slug == "anonymous" }
      ?? choices.contains { $0.id == boardID && $0.slug == "anonymous" }
  }
  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: tight ? 6 : 14) {
        if !tight || field == nil {
          if let topic {
            Text(topic.title).font(.headline).lineLimit(2)
          } else {
            if choices.isEmpty {
              Text("目前没有可发帖的板块，请检查账号权限或刷新。")
              Button("刷新板块") { Task { await account.refresh() } }
            } else {
              HStack {
                Picker("板块", selection: $boardID) {
                  Text("选择一个板块").tag("")
                  ForEach(choices) { b in Text(b.name).tag(b.id) }
                }
                let extra = account.boards.filter(\.canAdd)
                if !extra.isEmpty {
                  Menu(tags.isEmpty ? "添加标签" : "标签 · \(tags.count)") {
                    ForEach(extra) { tag in
                      Toggle(
                        tag.name,
                        isOn: Binding(
                          get: { tags.contains(tag.id) },
                          set: { if $0 { tags.insert(tag.id) } else { tags.remove(tag.id) } }))
                    }
                  }
                }
              }
            }
          }
          if anonymous {
            Label("此板块对普通读者匿名，管理人员可查看真实身份。", systemImage: "theatermasks").font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        if topic == nil && (!tight || field != .content) {
          TextField("帖子标题（3 至 80 字）", text: $title).font(.title2.bold()).textFieldStyle(.plain)
            #if os(iOS)
              .focused($titleFocused)
            #else
              .focused($field, equals: .title)
            #endif
            .submitLabel(.next).onSubmit { field = .content }
          if !title.isEmpty && !(3...80).contains(title.clean.count) {
            Text("标题需 3 至 80 字，当前 \(title.clean.count) 字").font(.caption).foregroundStyle(.red)
          }
        }
        Divider()
        ZStack(alignment: .topLeading) {
          if text.isEmpty && !composing {
            Text(topic == nil ? "分享你的想法…" : "说说你的看法…").foregroundStyle(.secondary).padding(.top, 8)
              .padding(.leading, 5).allowsHitTesting(false).accessibilityHidden(true)
          }
          Group {
            #if os(iOS)
              PostEditor(text: $text, command: $command, focused: $bodyFocused, composing: $composing)
            #else
              ComposerEditor(text: $text, command: $command).font(.body).scrollContentBackground(.hidden)
                .focused($field, equals: .content).scrollDismissesKeyboard(.interactively)
            #endif
          }
            .onChange(of: text) { if editing == nil, let topic, field == .content { realtime.typed(in: topic.id) } }
            .accessibilityLabel(topic == nil ? "帖子正文" : "回复内容")
        }
        if !notice.isEmpty { Text(notice).foregroundStyle(.red) }
        if !tight || field == nil {
          HStack {
            if account.member != nil {
              Menu {
                Button("从文件库插入", systemImage: "tray") {
                  field = nil
                  library = true
                }
                if account.permissions.flag("fof-upload.canUpload") {
                  Button("上传照片", systemImage: "photo") {
                    field = nil
                    photos = true
                  }
                  Button("上传文件", systemImage: "folder") {
                    field = nil
                    picking = true
                  }
                }
              } label: {
                Label("附件", systemImage: "paperclip").frame(minHeight: 40)
              }
            }
            if topic == nil && account.permissions.flag("canStartPolls")
              && account.permissions.flag("discussionPollsEnabled")
            {
              Button {
                field = nil
                polling = true
              } label: {
                Label(poll == nil ? "投票" : "编辑投票", systemImage: "chart.bar").frame(minHeight: 40)
              }
            }
            Menu {
              Button("标题", systemImage: "textformat.size") { format("## ", sample: "标题", line: true) }
              Button("粗体", systemImage: "bold") { format("**", "**") }.keyboardShortcut("b")
              Button("斜体", systemImage: "italic") { format("*", "*") }.keyboardShortcut("i")
              Button("删除线", systemImage: "strikethrough") { format("~~", "~~") }
              Button("引用", systemImage: "quote.opening") { format("> ", line: true) }
              Button("剧透", systemImage: "eye.slash") { format(">!", "!<", sample: "剧透内容") }
              Button("代码", systemImage: "chevron.left.forwardslash.chevron.right") { format("`", "`", sample: "代码") }
              Button("链接", systemImage: "link") { format("[", "](https://)", sample: "链接文字") }
              Button("图片", systemImage: "photo") { format("![", "](https://)", sample: "图片说明") }
              Button("无序列表", systemImage: "list.bullet") { format("- ", line: true) }
              Button("有序列表", systemImage: "list.number") { format("1. ", line: true) }
              Divider()
              Button("提及茶友、用户组或板块", systemImage: "at") { field = nil; mentions = true }
            } label: {
              Label("格式与提及", systemImage: "textformat").labelStyle(.iconOnly).frame(minWidth: 40, minHeight: 40)
            }
            Spacer()
            Text("\(text.count) 字")
          }.font(.footnote).buttonStyle(.borderless).disabled(composing)
        }
      }.padding(.horizontal, 20).padding(.vertical, tight ? 4 : 14).disabled(submitting)
        .navigationTitle(editing != nil ? "编辑内容" : topic == nil ? "发布新帖" : "回复帖子")
        #if os(iOS)
          .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
          #if os(iOS)
            if field != nil {
              ToolbarItem(placement: .topBarTrailing) { HideKeyboard { field = nil } }
            }
          #endif
          ToolbarItem(placement: .cancellationAction) {
            Button("取消") {
              field = nil
              if !composing && text == initialText && title.isEmpty && poll == nil {
                dismiss()
              } else {
                confirm = true
              }
            }
            .disabled(submitting)
          }
          ToolbarItem(placement: .confirmationAction) {
            Button(submitting ? "提交中…" : editing != nil ? "保存" : "发布", action: send).disabled(
              composing || submitting || text.clean.isEmpty || (editing != nil && text == initialText)
                || (quote != nil && text.clean == initialText.clean) || poll?.valid == false
                || (topic == nil
                  && (!(3...80).contains(title.clean.count)
                    || !choices.contains { $0.id == boardID }))
            ).keyboardShortcut(.return, modifiers: .command)
          }
        }
    }.interactiveDismissDisabled(composing || submitting || text != initialText || !title.isEmpty || poll != nil)
      .sheet(isPresented: $polling) {
        PollEditor(poll: $poll, limit: account.permissions["pollMaxOptions"] as? Int ?? 10)
      }
      .alert("放弃未发布的内容？", isPresented: $confirm) {
        Button("继续编辑", role: .cancel) {}
        Button("放弃", role: .destructive) { dismiss() }
      }
      .onAppear {
        guard !initialized else { return }
        initialized = true
        if let preferred, choices.contains(preferred) { boardID = preferred.id }
        if let editing { text = editing.attrs.string("content") }
        if let quote {
          text =
            "> #\(quote.number) " + quote.body.replacingOccurrences(of: "\n", with: "\n> ") + "\n\n"
        }
        initialText = text
      }
      .modifier(
        PhotoImport(show: $photos, busy: $submitting, error: $notice) { file in
          try await insert(account.client.upload(file))
        }
      )
      .sheet(isPresented: $mentions) {
        ComposerMentions { command = ComposerEdit(prefix: " " + $0) }
      }
      .sheet(isPresented: $library) {
        if let member = account.member {
          NavigationStack {
            UploadLibrary(member: member, selectionKey: "bbcode") { row in
              addAttachment(row.a.string("bbcode"))
              library = false
            }.toolbar { Button("关闭") { library = false } }
          }
          #if os(macOS)
            .frame(minWidth: 440, minHeight: 400)
          #endif
        }
      }
      .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
        submitting = true
        notice = ""
        Task {
          defer { submitting = false }
          do {
            try await insert(account.client.upload(result.get()))
          } catch { notice = error.localizedDescription }
        }
      }
      #if os(macOS)
        .frame(width: 580, height: 500)
      #endif
  }
  func insert(_ response: JSON) throws {
    guard let code = response.list("data").first?.attrs.string("bbcode"), !code.isEmpty else {
      throw TeaError("未收到附件插入代码")
    }
    addAttachment(code)
  }
  private func format(_ prefix: String, _ suffix: String = "", sample: String = "文字", line: Bool = false) {
    command = ComposerEdit(prefix: prefix, suffix: suffix, sample: sample, line: line)
  }
  private func addAttachment(_ code: String) {
    text += (text.isEmpty ? "" : "\n") + code + "\n"
  }
  func send() {
    guard !submitting, !composing else { return }
    field = nil
    submitting = true
    notice = ""
    Task {
      defer { submitting = false }
      do {
        if let editing {
          try await account.client.patch("posts", editing.id, ["content": text.clean])
        } else {
          let body = Client.payload(
            text: text.clean, topic: topic, title: title.clean, boardID: boardID, tags: tags,
            poll: poll)
          _ = try await account.client.fetch(
            topic == nil ? "api/discussions" : "api/posts", body: body)
        }
        account.revision += 1
        dismiss()
      } catch { notice = error.localizedDescription }
    }
  }
}
