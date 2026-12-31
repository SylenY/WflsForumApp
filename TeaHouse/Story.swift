import SwiftUI
import UniformTypeIdentifiers

struct Story: View {
  @EnvironmentObject var account: Account
  @ObservedObject var chat: Chat
  @State private var photos = false
  @State private var picking = false
  @State private var loadingFiles = false
  @State private var showHistory = false
  @State private var composing = false
  #if os(iOS)
    @State private var editing = false
  #else
    @FocusState private var editing: Bool
  #endif
  @Environment(\.dynamicTypeSize) private var textSize
  #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSize
    private var compact: Bool { verticalSize == .compact || textSize.isAccessibilitySize }
    private let keepFooter = false
  #else
    private var compact: Bool { false }
    private let keepFooter = true
  #endif
  @State private var pending: DraftAction?
  @State private var followLatest = true
  private enum DraftAction {
    case new, history
    case example(String)
  }
  private func choose(_ action: DraftAction) {
    if !chat.hasDraft {
      perform(action)
    } else {
      editing = false
      pending = action
    }
  }
  private func perform(_ action: DraftAction) {
    switch action {
    case .new:
      chat.reset()
      editing = true
    case .history:
      editing = false
      showHistory = true
    case .example(let question):
      chat.draft = question
      editing = true
    }
  }
  var eligible: Bool { account.member?.admin == true || account.member?.verified == true }
  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        if !eligible {
          gate
        } else if chat.ready {
          transcript
          editor.padding(.top, 6).layoutPriority(1)
        } else if chat.busy {
          ProgressView("正在连接说书人…").frame(maxHeight: .infinity)
        } else {
          Retry(message: chat.problem) { Task { await chat.connect(account.client) } }.frame(
            maxHeight: .infinity)
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.wash)
        .navigationTitle(chat.title)
        #if os(iOS)
          .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
          #if os(iOS)
            if editing {
              ToolbarItem(placement: .topBarLeading) { HideKeyboard { editing = false } }
            }
          #endif
          if chat.ready && eligible {
            ToolbarItem(placement: .automatic) {
              Button {
                perform(.history)
              } label: {
                Label("历史对话", systemImage: "clock.arrow.circlepath")
              }.disabled(chat.busy || chat.sending || loadingFiles)
            }
            ToolbarItem(placement: .primaryAction) {
              Button {
                choose(.new)
              } label: {
                Label("新对话", systemImage: "plus.bubble")
              }.keyboardShortcut("n", modifiers: [.command, .shift]).disabled(
                chat.busy || chat.sending || loadingFiles)
            }
          }
        }
    }.task(id: eligible) { if eligible && !chat.ready { await chat.connect(account.client) } }
      .onDisappear { editing = false }
      .sheet(isPresented: $showHistory) { History(chat: chat) }
      .modifier(
        PhotoImport(show: $photos, busy: $loadingFiles, error: $chat.problem) { file in
          guard chat.files.count < 4 else { throw TeaError("每条消息最多添加 4 个附件") }
          chat.files.append(file)
        }
      )
      .fileImporter(
        isPresented: $picking,
        allowedContentTypes: [
          .png, .jpeg, .webP, .pdf, .plainText, UTType(filenameExtension: "md") ?? .text,
        ], allowsMultipleSelection: true
      ) { result in
        loadingFiles = true
        Task {
          defer { loadingFiles = false }
          do {
            let urls = try result.get()
            guard urls.count + chat.files.count <= 4 else { throw TeaError("每条消息最多添加 4 个附件") }
            var added = [DraftFile]()
            for url in urls { added.append(try await DraftFile.read(url)) }
            chat.files += added
          } catch { chat.problem = error.localizedDescription }
        }
      }
      .alert(
        "要替换当前草稿吗？",
        isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
        presenting: pending
      ) { action in
        Button("替换草稿", role: .destructive) { perform(action) }
        Button("保留草稿", role: .cancel) {}
      }
  }
  var gate: some View {
    ScrollView {
      VStack(spacing: 14) {
        Banner(icon: "book.pages.fill", title: "茶馆说书人", subtitle: "查武外梗百科、整理词条草稿，或一起拆解一道难题。")
        examples
        if account.member == nil {
          Button("登录茶馆") { account.loginSheet = true }.disabled(account.busy).buttonStyle(
            .borderedProminent
          ).tint(.jade).controlSize(.large)
          Text("说书人向已通过学生认证的茶馆账号开放").font(.footnote).foregroundStyle(.secondary)
        } else {
          if let me = account.member {
            NavigationLink("完成学生认证") { MemberSettings(me: me, verification: true) }
          }
          Button("已完成认证，刷新状态") { Task { await account.refresh() } }.disabled(account.busy)
        }
        if let problem = account.problem { Text(problem).foregroundStyle(.secondary) }
      }.frame(maxWidth: 470).padding(24).frame(maxWidth: .infinity)
    }
  }
  var examples: some View {
    VStack(spacing: 10) {
      ForEach(chat.examples, id: \.self) { s in
        Button {
          if chat.ready {
            choose(.example(s))
          } else if account.member == nil {
            chat.draft = s
            account.loginSheet = true
          }
        } label: {
          HStack {
            Text(s).multilineTextAlignment(.leading)
            Spacer()
            Image(systemName: "arrow.up.left").foregroundStyle(Color.ink)
          }.padding(15).background(Color.paper, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.secondary.opacity(0.16)))
        }.buttonStyle(.plain).disabled(
          chat.busy || (!chat.ready && (account.member != nil || account.busy)))
      }
    }.padding(.bottom, 16)
  }
  var transcript: some View {
    ScrollViewReader { reader in
      ScrollView {
        LazyVStack(spacing: 20) {
          if chat.messages.isEmpty {
            if !editing || keepFooter {
              Banner(icon: "book.pages.fill", title: "今天想聊点什么？", subtitle: "查词条、写草稿、学习辅导")
            }
            examples
          }
          ForEach(chat.messages) { m in
            Bubble(message: m, generating: chat.sending && chat.messages.last?.id == m.id)
              .onTapGesture { editing = false }
          }
          Color.clear.frame(height: 2).id("end")
        }.frame(maxWidth: 740).padding(18).frame(maxWidth: .infinity)

      }.scrollDismissesKeyboard(.interactively)
        .contentShape(Rectangle()).onTapGesture { editing = false }
        .simultaneousGesture(
          DragGesture(minimumDistance: 12).onChanged { value in
            if value.translation.height > 10 && chat.sending { followLatest = false }
          }
        )
        .overlay(alignment: .bottomTrailing) {
          if !followLatest {
            Button {
              followLatest = true
              reader.scrollTo("end", anchor: .bottom)
            } label: {
              Image(systemName: "arrow.down").frame(width: 44, height: 44).background(
                .regularMaterial, in: Circle())
            }
            .buttonStyle(.plain).accessibilityLabel("回到最新消息").padding(8)
          }
        }
        .onChange(of: chat.messages.last?.text) {
          if !chat.messages.isEmpty && followLatest { reader.scrollTo("end", anchor: .bottom) }
        }
        .onChange(of: chat.messages.last?.refs) {
          if followLatest { reader.scrollTo("end", anchor: .bottom) }
        }
        .onChange(of: chat.messages.first?.id, initial: true) {
          followLatest = true
          if !chat.messages.isEmpty { reader.scrollTo("end", anchor: .bottom) }
        }
        .onChange(of: chat.messages.count) {
          followLatest = true
          if !chat.messages.isEmpty { reader.scrollTo("end", anchor: .bottom) }
        }
        .onChange(of: editing) {
          if editing && followLatest && !chat.messages.isEmpty {
            reader.scrollTo("end", anchor: .bottom)
          }
        }
    }
  }
  var editor: some View {
    VStack(spacing: 9) {
      if chat.busy || loadingFiles { ProgressView() }
      if !chat.files.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack {
            ForEach(chat.files) { file in
              Button {
                chat.files.removeAll { $0.id == file.id }
              } label: {
                Label(file.filename, systemImage: "xmark.circle.fill").font(.caption).lineLimit(1)
                  .frame(maxWidth: 200, minHeight: 36).padding(.horizontal, 8).background(
                    Color.paper, in: Capsule())
              }.buttonStyle(.plain).accessibilityLabel("移除" + file.filename)
            }
          }
        }
      }
      if !chat.problem.isEmpty {
        HStack {
          Text(chat.problem).font(.footnote).lineLimit(3)
          if !chat.stopped {
            Button("重新连接") { Task { await chat.connect(account.client) } }.disabled(
              chat.sending || chat.busy)
          }
          Button {
            chat.problem = ""
          } label: {
            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
          }.accessibilityLabel("关闭提示")
        }
      }
      HStack(alignment: .bottom, spacing: 4) {
        Menu {
          Button("从照片图库选择", systemImage: "photo") {
            editing = false
            photos = true
          }
          Button("从文件选择", systemImage: "folder") {
            editing = false
            picking = true
          }
        } label: {
          Image(systemName: "paperclip").frame(width: 40, height: 44)
        }.fixedSize().accessibilityLabel("添加附件").disabled(
          chat.busy || chat.sending || loadingFiles || chat.files.count >= 4)
        #if os(iOS)
          QuestionField(draft: $chat.draft, composing: $composing, focus: $editing, lines: compact ? 2 : 6)
            .disabled(chat.busy)
            .overlay(alignment: .topLeading) {
              if chat.draft.isEmpty {
                Text("问问说书人…").foregroundStyle(.secondary).allowsHitTesting(false)
                  .accessibilityHidden(true)
              }
            }
            .padding(.vertical, 10).padding(.leading, 10)
            .contentShape(Rectangle()).onTapGesture { if !chat.busy { editing = true } }
        #else
          TextField("问问说书人…", text: $chat.draft, axis: .vertical).focused($editing).lineLimit(1...6)
            .textFieldStyle(.plain).padding(10).disabled(chat.busy)
        #endif
        if chat.sending {
          Button {
            chat.stop()
          } label: {
            Image(systemName: "stop.circle.fill").font(.title).frame(minWidth: 44, minHeight: 44)
          }.accessibilityLabel("停止生成")
        } else {
          Button {
            editing = false
            chat.send(account.client)
          } label: {
            Image(systemName: "arrow.up.circle.fill").font(.title).frame(
              minWidth: 44, minHeight: 44)
          }.accessibilityLabel("发送").keyboardShortcut(.return, modifiers: .command).disabled(
            composing || !chat.hasDraft || chat.busy || loadingFiles)
        }
      }.buttonStyle(.borderless).padding(4).background(
        Color.paper, in: RoundedRectangle(cornerRadius: 18)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 18).strokeBorder(
          editing ? Color.ink.opacity(0.6) : Color.secondary.opacity(0.18)
        ).allowsHitTesting(false))
      if !editing || keepFooter {
        Text("对话保存在服务器，内容会发送给第三方模型。请勿输入敏感信息。\n" + chat.quota).multilineTextAlignment(.center).font(
          .caption2
        ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }.frame(maxWidth: 740).padding(.horizontal).padding(.bottom, 10)
  }
}
struct Bubble: View {
  let message: Message
  let generating: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ForEach(message.attachments) { item in AttachmentButton(item: item) }
      if message.text.isEmpty && message.attachments.isEmpty {
        if generating {
          ProgressView().accessibilityLabel("正在生成回答")
        } else if message.refs.isEmpty {
          Text("暂无文字内容").foregroundStyle(.secondary)
        }
      } else {
        FormulaText(source: message.text, markdown: !message.mine)
      }
      ForEach(Array(message.refs.enumerated()), id: \.offset) { index, ref in
        let label = "[\(ref.number ?? index+1)] \(ref.label)"
        if let url = ref.url?.secureURL {
          NativeLink(url) { Text(label) }.font(.footnote)
        } else {
          Text(label).font(.footnote).foregroundStyle(.secondary)
        }
      }
    }.textSelection(.enabled).padding(15).background(
      message.mine ? Color.jade.opacity(0.14) : Color.paper, in: RoundedRectangle(cornerRadius: 17)
    ).frame(maxWidth: .infinity, alignment: message.mine ? .trailing : .leading)
  }
}
