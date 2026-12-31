import SwiftUI
import UniformTypeIdentifiers

struct History: View {
  @Environment(\.dismiss) var dismiss
  @EnvironmentObject var account: Account
  @ObservedObject var chat: Chat
  @StateObject private var op = OperationState()
  @State private var search = ""
  @State private var name = ""
  @State private var rename: Conversation?
  @State private var target: Conversation?
  @State private var deleting = false
  @State private var opening: Conversation?
  var filtered: [Conversation] {
    chat.list.filter {
      search.clean.isEmpty || $0.title.localizedCaseInsensitiveContains(search.clean)
    }
  }
  var body: some View {
    NavigationStack {
      List {
        ForEach(filtered) { row in
          HStack {
            Button {
              if chat.hasDraft { opening = row } else { open(row) }
            } label: {
              Label(row.title, systemImage: chat.id == row.id ? "bubble.left.fill" : "bubble.left")
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Menu {
              Button("重命名") {
                name = row.title
                rename = row
              }
              Button("删除", role: .destructive) {
                target = row
                deleting = true
              }
            } label: {
              Label("管理对话", systemImage: "ellipsis.circle").labelStyle(.iconOnly).frame(
                minWidth: 40, minHeight: 44)
            }.fixedSize().buttonStyle(.borderless)
          }
        }
      }.searchable(text: $search, prompt: "搜索对话标题").overlay {
        if filtered.isEmpty && !op.busy {
          ContentUnavailableView(search.isEmpty ? "暂无对话" : "没有匹配的对话", systemImage: "bubble.left")
        }
      }
      .navigationTitle("历史对话").toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
        ToolbarItem {
          Menu {
            Button("刷新历史") { refresh() }
            Button("清空历史", role: .destructive) {
              target = nil
              deleting = true
            }.disabled(chat.list.isEmpty)
          } label: {
            Label("更多操作", systemImage: "ellipsis.circle")
          }
        }
      }.task { refresh() }
    }.alert(
      "重命名对话", isPresented: Binding(get: { rename != nil }, set: { if !$0 { rename = nil } }),
      presenting: rename
    ) { row in
      TextField("标题", text: $name)
      Button("取消", role: .cancel) {}
      Button("保存") { op.run { try await chat.rename(row, name, account.client) } }.disabled(
        !(1...100).contains(name.clean.unicodeScalars.count))
    }.alert(target.map { "删除“" + $0.title + "”及其附件？" } ?? "永久清空全部对话和附件？", isPresented: $deleting) {
      Button("取消", role: .cancel) {}
      Button("永久删除", role: .destructive) {
        let row = target
        op.run { try await chat.delete(row, account.client) }
      }
    } message: {
      Text("此操作会同步到所有设备，无法撤销。")
    }
    .alert(
      "打开对话将替换当前草稿和附件",
      isPresented: Binding(get: { opening != nil }, set: { if !$0 { opening = nil } }),
      presenting: opening
    ) { row in
      Button("取消", role: .cancel) {}
      Button("打开", role: .destructive) { open(row) }
    }.working(op).interactiveDismissDisabled(op.busy)
    #if os(macOS)
      .frame(width: 460, height: 540)
    #endif
  }
  func refresh() { op.run { chat.list = try await account.client.history() } }
  func open(_ row: Conversation) {
    dismiss()
    Task { await chat.open(row, account.client) }
  }
}
struct StoredFile: FileDocument {
  static let readableContentTypes: [UTType] = [.data]
  var data: Data
  init(_ data: Data) { self.data = data }
  init(configuration: ReadConfiguration) throws {
    data = configuration.file.regularFileContents ?? Data()
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}
struct AttachmentButton: View {
  let item: Attachment
  @EnvironmentObject var account: Account
  @StateObject private var op = OperationState()
  @State private var document: StoredFile?
  @State private var exporting = false
  var body: some View {
    Button {
      op.run {
        document = try await StoredFile(account.client.download(item))
        exporting = true
      }
    } label: {
      Label(item.filename, systemImage: "arrow.down.doc").lineLimit(2)
    }
    .fileExporter(
      isPresented: $exporting, document: document, contentType: .data,
      defaultFilename: (item.filename as NSString).lastPathComponent
    ) { result in
      document = nil
      if case .failure(let e) = result { op.error = e.localizedDescription }
    }.working(op)
  }
}
