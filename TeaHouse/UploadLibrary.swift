import SwiftUI
import UniformTypeIdentifiers

struct UploadLibrary: View {
  let member: Member
  var selectionKey = "url"
  var select: ((PageRow) -> Void)? = nil
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var picker = false
  @State private var shared = false
  @State private var canAccessShared = false
  @State private var canUploadShared = false
  @State private var revision = 0
  var body: some View {
    VStack(spacing: 0) {
      if canAccessShared {
        Picker("文件范围", selection: $shared) {
          Text("个人").tag(false)
          Text("共享").tag(true)
        }.pickerStyle(.segmented).padding(.horizontal).padding(.top, 8)
      }
      Pages(path: "files", params: shared ? ["filter[shared]": "1"] : ["filter[user]": member.id], empty: "暂无文件", revision: revision) { row in
        if let select {
          Button { select(row) } label: { fileLabel(row) }
            .disabled(row.a.string(selectionKey).isEmpty)
        } else {
          NavigationLink { UploadDetails(row: row) { revision += 1 } } label: { fileLabel(row) }
        }
      }
    }.navigationTitle("上传文件").toolbar {
      if account.member?.id == member.id && (shared ? canUploadShared : account.permissions.flag("fof-upload.canUpload")) {
        Button { picker = true } label: { Label("上传文件", systemImage: "arrow.up.document") }
      }
    }.fileImporter(isPresented: $picker, allowedContentTypes: [.item]) { result in
      operation.run {
        let response = try await account.client.upload(result.get(), shared: shared)
        revision += 1
        if let select, let row = response.list("data").first {
          let selected = PageRow(data: row, document: Document(response))
          if !selected.a.string(selectionKey).isEmpty { select(selected) }
        }
      }
    }.working(operation)
      .task {
        guard let actor = account.member,
          let profile = try? await account.client.fetch("api/users/" + actor.id).obj("data").attrs else { return }
        canUploadShared = profile.flag("fof-upload-uploadSharedFiles")
        canAccessShared = profile.flag("fof-upload-accessSharedFiles") || canUploadShared
      }
  }
  private func fileLabel(_ row: PageRow) -> some View {
    Label {
      VStack(alignment: .leading) {
        Text(row.a.string("baseName"))
        Text(row.a.string("humanSize")).font(.caption).foregroundStyle(.secondary)
      }
    } icon: { Image(systemName: "doc") }
  }
}

private struct UploadDetails: View {
  let row: PageRow
  let changed: () -> Void
  @EnvironmentObject private var account: Account
  @Environment(\.dismiss) private var dismiss
  @StateObject private var operation = OperationState()
  @State private var document: StoredFile?
  @State private var export = false
  @State private var remove = false
  private var name: String { (row.a.string("baseName") as NSString).lastPathComponent }
  private var url: URL? {
    URL(string: row.a.string("url"), relativeTo: Client.forum)?.absoluteURL
  }
  var body: some View {
    Form {
      LabeledContent("文件", value: name)
      LabeledContent("大小", value: row.a.string("humanSize"))
      if let url, url.scheme == "https" {
        Button("下载文件") {
          operation.run {
            document = try await StoredFile(account.client.downloadForumFile(url))
            export = true
          }
        }
        ShareLink("分享链接", item: url)
      }
      if !row.a.string("bbcode").isEmpty { ShareLink("分享帖子引用代码", item: row.a.string("bbcode")) }
      if row.a.flag("canHide") {
        Button(row.a.flag("hidden") ? "取消隐藏" : "从文件库隐藏") {
          operation.run {
            _ = try await account.client.fetch("api/fof/upload/hide", body: ["uuid": row.a.string("uuid")], method: "PATCH")
            changed()
            dismiss()
          }
        }
      }
      if row.a.flag("canDelete") { Button("删除文件", role: .destructive) { remove = true } }
    }.navigationTitle("文件详情").formStyle(.grouped)
      .fileExporter(isPresented: $export, document: document, contentType: .data, defaultFilename: name) { result in
        document = nil
        if case .failure(let error) = result { operation.error = error.localizedDescription }
      }
      .confirmationDialog("已发送的帖子中也可能无法使用此文件。确定删除？", isPresented: $remove, titleVisibility: .visible) {
        Button("删除文件", role: .destructive) {
          operation.run {
            _ = try await account.client.fetch("api/files/" + row.id, method: "DELETE")
            changed()
            dismiss()
          }
        }
      }.working(operation)
  }
}
