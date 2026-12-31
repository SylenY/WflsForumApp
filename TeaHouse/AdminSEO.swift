import SwiftUI

struct AdminSEO: View {
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  @StateObject private var op = OperationState()
  @State private var allPosts = false
  @State private var review = Date().addingTimeInterval(86_400 * 90)
  @State private var sitemap = ""
  private var settings: JSON { store.snapshot?.settings ?? [:] }
  var body: some View {
    Form {
      Section("站点摘要与预览") {
        NavigationLink("搜索结果和分享卡片") {
          AdminSettingsForm(title: "搜索结果和分享卡片", fields: [
            .init("forum_title", "站点标题"), .init("forum_description", "站点简介", .paragraph),
            .init("forum_keywords", "关键词（逗号分隔）", .paragraph),
            .init("seo_twitter_card_size", "分享卡片尺寸", .labels(["large": "大图", "summary": "摘要"])),
            .init("seo_noindex_profiles", "禁止索引茶友主页", .toggle)
          ])
        }
        let path = settings.string("seo_social_media_image_path")
        let url = (store.snapshot?.payload.obj("forum").attrs.string("seo_social_media_imageUrl") ?? "").secureURL
        AdminUploadControl(title: "上传默认分享图", path: "api/seo_social_media_image", field: "seo_social_media_image", delete: !path.isEmpty, preview: url) { _ in try await store.reload(account) }
      }
      Section("索引规则") {
        NavigationLink("不索引的标签") { AdminSEOListSetting(domains: false) }
        NavigationLink("外链域名白名单") { AdminSEOListSetting(domains: true) }
        Toggle("允许抓取所有回复", isOn: $allPosts)
        Button("保存抓取设置") { save(["seo_post_crawler": allPosts ? "1" : "0", "seo_reviewed_post_crawler": "1"]) }
      }
      Section("页面元数据") {
        NavigationLink("查看已配置的页面") {
          Pages(path: "seo_meta", params: [:], empty: "暂无已配置页面", revision: 0) { row in
            let a = row.a
            NavigationLink(a.string("title").isEmpty ? a.string("objectType") + " · " + a.string("objectId") : a.string("title")) {
              NativeSEOMetadata(resourceID: row.id)
            }
          }.navigationTitle("页面元数据")
        }
      }
      Section("健康检查") {
        LabeledContent("HTTPS", value: Client.forum.scheme == "https" ? "已启用" : "未启用")
        LabeledContent("站点简介", value: settings.string("forum_description").clean.isEmpty ? "待配置" : "已配置")
        LabeledContent("默认分享图", value: settings.string("seo_social_media_image_path").isEmpty ? "待配置" : "已配置")
        LabeledContent("抓取配置", value: settings.string("seo_reviewed_post_crawler").isEmpty ? "待确认" : "已确认")
        Button("检查站点地图") { op.run { sitemap = try await account.client.sitemap() } }
        if !sitemap.isEmpty { Text(sitemap).font(.footnote).textSelection(.enabled) }
        LabeledContent("搜索引擎登记", value: settings.flag("seo_reviewed_search_engines") ? "已确认" : "待确认")
        Button("确认已检查搜索引擎登记") { save(["seo_reviewed_search_engines": "1"]) }
        DatePicker("下次复核日期", selection: $review, displayedComponents: .date)
        Button("保存复核日期") { save(["seo_review_settings": ISO8601DateFormatter().string(from: review)]) }
      }
    }.inputForm().working(op).navigationTitle("搜索引擎优化")
      .onAppear {
        allPosts = settings.flag("seo_post_crawler")
        if let date = settings.string("seo_review_settings").isoDate { review = date }
      }
  }
  private func save(_ values: JSON) {
    op.run {
      _ = try await account.client.fetch("api/settings", body: values)
      try await store.reload(account)
    }
  }
}

private struct AdminSEOListSetting: View {
  let domains: Bool
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  @StateObject private var op = OperationState()
  @State private var input = ""
  @State private var selected: Set<String> = []
  @State private var tags: [AdminRow] = []
  @State private var loaded = false
  private var key: String { domains ? "seo_dofollow_domains" : "seo_noindex_tags" }
  var body: some View {
    Form {
      if domains {
        Section("允许搜索引擎跟踪的外链域名") {
          ForEach(selected.sorted(), id: \.self) { domain in
            HStack {
              Text(domain); Spacer()
              Button(role: .destructive) { selected.remove(domain) } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless).accessibilityLabel("移除 " + domain)
            }
          }
          TextField("域名，例如 example.org", text: $input)
          Button("添加域名") {
            op.run {
              let candidate = input.clean.lowercased()
              let host = URLComponents(string: "https://" + candidate)?.host
              guard host == candidate && candidate.contains(".") else { throw TeaError("请输入完整域名") }
              selected.insert(candidate); input = ""
            }
          }.disabled(input.clean.isEmpty)
        }
      } else {
        Section("禁止搜索引擎索引") {
          ForEach(tags) { tag in
            Toggle(tag.data.string("name"), isOn: Binding(get: { selected.contains(tag.id) }, set: {
              if $0 { selected.insert(tag.id) } else { selected.remove(tag.id) }
            }))
          }
        }
      }
      Button("保存") { op.run {
        let bytes = try JSONEncoder().encode(selected.sorted())
        _ = try await account.client.fetch("api/settings", body: [key: String(decoding: bytes, as: UTF8.self)])
        try await store.reload(account)
      } }.disabled(!loaded)
    }.inputForm().working(op).navigationTitle(domains ? "外链域名" : "不索引的标签")
      .onAppear { if !loaded { op.run {
        let stored = store.snapshot?.settings.string(key) ?? "[]"
        let values = (try? JSONSerialization.jsonObject(with: Data(stored.utf8))) as? [Any] ?? []
        selected = Set(values.compactMap { ($0 as? String) ?? ($0 as? NSNumber)?.stringValue })
        if !domains { tags = try await account.client.adminRows("tags") }
        loaded = true
      } } }
  }
}

struct NativeSEOMetadata: View {
  let resourceID: String
  @EnvironmentObject private var account: Account
  @Environment(\.dismiss) private var dismiss
  @StateObject private var op = OperationState()
  @State private var id = ""
  @State private var imageGroup: String?
  @State private var flags: [String: Bool] = [:]
  @State private var values: [String: String] = [:]
  private let metadata: [AdminField] = [.init("title", "搜索结果标题"), .init("description", "搜索结果简介", .paragraph), .init("keywords", "关键词"), .init("estimatedReadingTime", "估计阅读分钟数")]
  private let robotFlags = ["robotsNoindex": "禁止索引", "robotsNofollow": "禁止跟踪链接", "robotsNoarchive": "禁止缓存", "robotsNoimageindex": "禁止图片索引", "robotsNosnippet": "禁止显示摘要"]
  private let groups = ["twitter", "openGraph"]
  private func social(_ key: String) -> [AdminField] {
    [.init(key + "Title", "标题"), .init(key + "Description", "简介", .paragraph),
     .init(key + "ImageSource", "图片来源", .labels(["auto": "自动", "custom": "自定义", "fof-upload": "茶馆文件库"])), .init(key + "Image", "图片网址")]
  }
  var body: some View {
    Form {
      if !id.isEmpty {
        Section("页面摘要") {
          toggle("autoUpdateData", "自动更新元数据")
          fields(metadata).disabled(flags["autoUpdateData"] == true)
        }
        Section("爬虫指令") {
          ForEach(robotFlags.keys.sorted(), id: \.self) { toggle($0, robotFlags[$0] ?? $0) }
        }
        ForEach(groups, id: \.self) { group in
          Section(group == "twitter" ? "X 分享卡片" : "Open Graph 分享卡片") {
            fields(social(group))
            if account.member != nil {
              Button("从文件库选择图片") { imageGroup = group }
            }
          }
        }
        Button("保存") { op.run { try await save(); dismiss() } }
      }
    }.inputForm().working(op).navigationTitle("页面元数据")
      .sheet(isPresented: Binding(get: { imageGroup != nil }, set: { if !$0 { imageGroup = nil } })) {
        if let member = account.member, let group = imageGroup {
          NavigationStack {
            UploadLibrary(member: member) { row in
              values[group + "Image"] = row.a.string("url")
              values[group + "ImageSource"] = "fof-upload"
              imageGroup = nil
            }.toolbar { Button("关闭") { imageGroup = nil } }
          }
          #if os(macOS)
            .frame(minWidth: 440, minHeight: 400)
          #endif
        }
      }
      .onAppear { if id.isEmpty { op.run { try await load() } } }
  }
  private func fields(_ items: [AdminField]) -> some View {
    ForEach(items) { row in
      AdminValueField(field: row, value: Binding(get: { values[row.id] ?? "" }, set: { values[row.id] = $0 }))
    }
  }
  private func toggle(_ key: String, _ label: String) -> some View {
    Toggle(label, isOn: Binding(get: { flags[key] ?? false }, set: { flags[key] = $0 }))
  }
  private func load() async throws {
    let row = try await account.client.fetch("api/seo_meta/" + resourceID).obj("data")
    guard !row.string("id").isEmpty else { throw TeaError("未返回页面元数据") }
    let attrs = row.attrs
    for key in ["autoUpdateData"] + robotFlags.keys.sorted() { flags[key] = attrs.flag(key) || attrs.string(key) == "1" }
    for field in metadata + groups.flatMap(social) {
      let value = attrs.string(field.id)
      values[field.id] = value.isEmpty && field.id.hasSuffix("ImageSource") ? "auto" : value
    }
    id = row.string("id")
  }
  private func save() async throws {
    var attrs: JSON = flags
    for (key, value) in values where !value.clean.isEmpty {
      if key == "estimatedReadingTime" {
        guard let number = Int(value.clean), number >= 0 else { throw TeaError("阅读时间应为非负整数") }
        attrs[key] = number
      } else if !key.hasSuffix("ImageSource") || value != "auto" {
        attrs[key] = value.clean
      }
    }
    _ = try await account.client.fetch("api/seo_meta/" + id, body: ["data": ["type": "seoMeta", "id": id, "attributes": attrs]], method: "PATCH")
  }
}
