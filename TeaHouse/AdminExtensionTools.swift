import SwiftUI
import UniformTypeIdentifiers

struct AdminUploadControl: View {
  let title: String
  let path: String
  let field: String
  var types: [UTType] = [.image]
  var delete = false
  var preview: URL? = nil
  var after: (JSON) async throws -> Void = { _ in }
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var importing = false
  @State private var deleting = false
  @State private var done = ""
  var body: some View {
    Group {
      if let preview { NativePhoto(url: preview) }
      Button(title) { importing = true }
      if delete { Button("移除\(title.replacingOccurrences(of: "上传", with: ""))", role: .destructive) { deleting = true } }
      if !done.isEmpty { Label(done, systemImage: "checkmark.circle").font(.footnote) }
    }.working(operation)
      .fileImporter(isPresented: $importing, allowedContentTypes: types) { result in operation.run {
        let url = try result.get()
        let file = try DraftFile(filename: url.lastPathComponent, data: Client.readFile(url, limit: 32 * 1_048_576))
        let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        try await after(account.client.multipart(file, path: path, field: field, mime: mime))
        done = "已提交文件"
      } }
      .confirmationDialog("移除此文件？", isPresented: $deleting) {
        Button("移除", role: .destructive) { operation.run {
          try await after(account.client.fetch(path, method: "DELETE"))
          done = "已移除文件"
        } }
      }
  }
}

struct AdminSearchIndex: View {
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var result: JSON = [:]
  @State private var confirm = false
  @State private var queued = false
  var body: some View {
    Form {
      Section("连接状态") {
        ForEach(result.keys.sorted(), id: \.self) { key in
          let value = result.string(key)
          if !value.isEmpty { LabeledContent(key, value: value) }
        }
        Button("测试连接") { operation.run { result = try await account.client.fetch("api/opensearch/status") } }
      }
      Section("搜索索引") {
        Button("重建索引") { confirm = true }
        if queued { Label("重建请求已进入队列", systemImage: "clock") }
      }
    }.inputForm().navigationTitle("搜索索引").working(operation)
    .confirmationDialog("重新建立茶馆搜索索引？", isPresented: $confirm) {
      Button("重建索引") { operation.run {
        _ = try await account.client.fetch("api/opensearch/rebuild", body: [:]); queued = true
      } }
    }
  }
}

struct AdminSitemap: View {
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  @StateObject private var operation = OperationState()
  @State private var report = ""
  @State private var check = false
  @State private var confirm = false
  var body: some View {
    Form {
      let text = store.snapshot?.settings.string("fof-sitemap.last_build_time") ?? ""
      if let stamp = Double(text) { LabeledContent("最近生成", value: Date(timeIntervalSince1970: stamp).formatted()) }
      else if !text.isEmpty { LabeledContent("最近生成", value: text) }
      Button("刷新状态") { operation.run { try await store.reload(account) } }
      Button("重新生成站点地图") { confirm = true }
      Button("检查已发布的站点地图") { operation.run {
        report = try await account.client.sitemap()
        check = true
      } }
    }.inputForm().working(operation).navigationTitle("站点地图")
      .alert("站点地图", isPresented: $check) { Button("好", role: .cancel) {} } message: { Text(report) }
      .confirmationDialog("重新生成站点地图？", isPresented: $confirm) {
        Button("提交生成任务") { operation.run {
          _ = try await account.client.fetch("api/fof-sitemap/build", method: "DELETE")
          try await store.reload(account)
          report = "已提交生成任务。"; check = true
        } }
      }
  }
}

struct AdminPWA: View {
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  @StateObject private var operation = OperationState()
  @State private var settings: JSON = [:]
  @State private var confirm = false
  var body: some View {
    Form {
      Section("配置检查") {
        ForEach(Array(settings.list("status_messages").enumerated()), id: \.offset) { _, row in
          Label(row.string("message").plain, systemImage: row.string("type") == "success" ? "checkmark.circle" : "exclamationmark.triangle")
        }
        Button("刷新配置状态") { operation.run { try await load() } }
      }
      Section("网页应用图标") {
        ForEach(settings["sizes"] as? [Int] ?? [48, 72, 96, 144, 196, 256, 512], id: \.self) { size in
          NavigationLink("\(size) × \(size)") {
            Form {
              let path = settings.obj("manifest").list("icons").first { $0.string("sizes") == "\(size)x\(size)" }?.string("src")
              let url = path.flatMap { URL(string: $0, relativeTo: Client.forum)?.absoluteURL }
              AdminUploadControl(title: "上传图标", path: "api/pwa/logo/\(size)", field: "pwa-icon-\(size)x\(size)", delete: url != nil, preview: url) { _ in try await load() }
            }.inputForm().navigationTitle("\(size) × \(size)")
          }
        }
      }
      Section("网页推送") {
        AdminUploadControl(title: "上传 Firebase 配置", path: "api/pwa/firebase-config", field: "file", types: [.json]) { _ in try await load() }
        Button("重新生成网页推送密钥", role: .destructive) { confirm = true }
      }
    }.inputForm().working(operation).navigationTitle("网页应用配置")
      .onAppear { if settings.isEmpty { operation.run { try await load() } } }
      .confirmationDialog("重置网页推送密钥？", isPresented: $confirm) {
        Button("重置", role: .destructive) { operation.run {
          _ = try await account.client.fetch("api/reset_vapid", body: [:]); try await load()
        } }
      } message: { Text("现有网页推送订阅可能需要重新建立。") }
  }
  private func load() async throws { settings = try await account.client.fetch("api/pwa/settings") }
}

struct AdminRanks: View {
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  @StateObject private var operation = OperationState()
  @State private var ranks: [AdminRow] = []
  @State private var confirm = false
  @State private var converted = false
  var body: some View {
    Form {
      Section("积分等级") {
        NavigationLink("新增等级") { Edit(row: nil, saved: load) }
        ForEach(ranks) { row in
          NavigationLink { Edit(row: row, saved: load) } label: { LabeledContent(row.data.string("name"), value: row.data.string("points") + " 分") }
        }
      }
      Section("排行榜前三名图片") {
        ForEach(1...3, id: \.self) { n in
          NavigationLink("第 \(n) 名") {
            Form {
              let setting = "fof-gamification.topimage\(n)_path"
              let name = store.snapshot?.settings.string(setting) ?? ""
              let asset = (store.snapshot?.payload.obj("forum").obj("attributes").string("assetsBaseUrl") ?? "").secureURL ?? Client.forum.appending(path: "assets")
              AdminUploadControl(title: "上传排名图片", path: "api/fof/gamification/topimage\(n)", field: "file", preview: name.isEmpty ? nil : asset.appending(path: name)) { _ in try await store.reload(account) }
              if !name.isEmpty { Button("恢复默认图片", role: .destructive) { operation.run {
                _ = try await account.client.fetch("api/settings", body: [setting: ""]); try await store.reload(account)
              } } }
            }.inputForm().navigationTitle("第 \(n) 名图片")
          }
        }
      }
      Section("数据迁移") {
        Button("将点赞转换为赞成票") { confirm = true }
        if converted { Label("已完成转换请求", systemImage: "checkmark.circle") }
      }
    }.inputForm().working(operation).navigationTitle("等级与排行榜").onAppear { operation.run { try await load() } }
      .confirmationDialog("转换茶馆的点赞记录？", isPresented: $confirm) {
        Button("转换") { operation.run { _ = try await account.client.fetch("api/fof/gamification/convert", body: [:]); converted = true } }
      }
  }
  private func load() async throws {
    ranks = try await account.client.adminRows("ranks").sorted { ($0.data["points"] as? Int ?? 0) < ($1.data["points"] as? Int ?? 0) }
  }
  struct Edit: View {
    let row: AdminRow?
    let saved: () async throws -> Void
    @EnvironmentObject private var account: Account
    @Environment(\.dismiss) private var dismiss
    @StateObject private var operation = OperationState()
    @State private var values: [String: String] = [:]
    @State private var confirm = false
    var body: some View {
      Form {
        TextField("名称", text: Binding(get: { values["name"] ?? "" }, set: { values["name"] = $0 }))
        TextField("所需积分", text: Binding(get: { values["points"] ?? "" }, set: { values["points"] = $0 }))
        TextField("颜色（如 #745735）", text: Binding(get: { values["color"] ?? "" }, set: { values["color"] = $0 }))
        Button("保存等级") { operation.run {
          guard let points = Int(values["points"] ?? "") else { throw TeaError("请输入有效积分") }
          try await account.client.adminSave("ranks", id: row?.id, fields: ["name": values["name", default: ""].clean, "points": points, "color": values["color", default: ""].clean]); try await saved(); dismiss()
        } }.disabled(values["name", default: ""].clean.isEmpty || Int(values["points", default: ""]) == nil)
        if row != nil { Button("删除等级", role: .destructive) { confirm = true } }
      }.inputForm().working(operation).navigationTitle(row == nil ? "新增等级" : "编辑等级")
        .onAppear { if values.isEmpty { for key in ["name", "points", "color"] { values[key] = row?.data.string(key) ?? "" } } }
        .confirmationDialog("删除这一等级？", isPresented: $confirm) {
          Button("删除", role: .destructive) { operation.run {
            guard let row else { return }
            _ = try await account.client.fetch("api/ranks/" + row.id, method: "DELETE"); try await saved(); dismiss()
          } }
        }
    }
  }
}
