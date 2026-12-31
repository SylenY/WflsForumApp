import SwiftUI

struct FlagQueue: View {
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var revision = 0
  @State private var selected: PageRow?
  var body: some View {
    Pages(path: "flags", params: [:], empty: "暂无待处理举报", revision: revision) { row in
      Button {
        selected = row
      } label: {
        VStack(alignment: .leading, spacing: 5) {
          let post = row.document.resource(row.data.relation("post").obj("data")) ?? [:]
          Text(post.attrs.string("contentHtml").plain).lineLimit(2)
          Text(row.a.string("reasonDetail").isEmpty ? "查看举报" : row.a.string("reasonDetail"))
            .font(.subheadline).foregroundStyle(.secondary)
        }
      }.buttonStyle(.plain)
    }.navigationTitle("举报队列")
      .sheet(item: $selected) { row in
        FlagDetails(row: row) { revision += 1; selected = nil }
      }
  }
}

private struct FlagDetails: View {
  let row: PageRow
  let changed: () -> Void
  @EnvironmentObject private var account: Account
  @Environment(\.dismiss) private var dismiss
  @StateObject private var operation = OperationState()
  @State private var confirm = false
  private var postID: String { row.data.relation("post").obj("data").identifier }
  var body: some View {
    let post = row.document.resource(row.data.relation("post").obj("data")) ?? [:]
    let topicID = post.relation("discussion").obj("data").identifier
    NavigationStack {
      Form {
        if let author = row.document.user(row.data) { LabeledContent("举报人", value: author.name) }
        if !row.a.string("reason").isEmpty { LabeledContent("举报分类", value: row.a.string("reason")) }
        if !row.a.string("reasonDetail").isEmpty { Text(row.a.string("reasonDetail")) }
        if !topicID.isEmpty {
          NavigationLink("查看被举报帖子") { RoutedRecord(key: topicID, post: Int(post.attrs.string("number"))) }
        }
        Button("标为已处理") { confirm = true }.disabled(postID.isEmpty)
      }.formStyle(.grouped).navigationTitle("举报详情").toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
      }.confirmationDialog("清除此帖的全部举报？", isPresented: $confirm, titleVisibility: .visible) {
        Button("清除举报", role: .destructive) {
          operation.run {
            _ = try await account.client.fetch("api/posts/" + postID + "/flags", method: "DELETE")
            changed()
          }
        }
      }.working(operation)
    }
    #if os(macOS)
    .frame(minWidth: 500, minHeight: 380)
    #endif
  }
}

