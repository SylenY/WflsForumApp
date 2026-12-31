import SwiftUI

struct AdminUploads: View {
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  private var settings: JSON { store.snapshot?.settings ?? [:] }
  private func settingsPage(_ title: String, _ fields: [AdminField]) -> some View {
    AdminSettingsForm(title: title, fields: fields.map { AdminField("fof-upload." + $0.id, $0.title, $0.kind) }, extensionID: "fof-upload")
  }
  var body: some View {
    Form {
      Section("文件") {
        NavigationLink("文件大小与扩展名") { settingsPage("文件限制", [
          .init("maxFileSize", "文件大小上限（KB）"), .init("whitelistedClientExtensions", "允许的文件扩展名", .paragraph)]) }
        NavigationLink("MIME 类型规则") { AdminUploadRules() }
        NavigationLink("检查文件 MIME 类型") { AdminMIMEInspection() }
      }
      Section("适配器") {
        NavigationLink("本地与 Imgur") { settingsPage("本地与 Imgur", [.init("cdnUrl", "本地文件 CDN"), .init("imgurClientId", "Imgur 客户端 ID")]) }
        NavigationLink("S3 对象存储") { settingsPage("S3 对象存储", [
          .init("awsS3Key", "访问密钥 ID"), .init("awsS3Secret", "访问密钥", .secret), .init("awsS3Bucket", "存储桶"),
          .init("awsS3Region", "区域"), .init("awsS3Endpoint", "服务地址"), .init("awsS3ACL", "访问控制", .select(["public-read", "private"])),
          .init("awsS3CustomUrl", "自定义访问地址"), .init("awsS3UsePathStyleEndpoint", "使用路径式地址", .toggle)]) }
        NavigationLink("七牛云") { settingsPage("七牛云", [.init("qiniuKey", "访问密钥 ID"), .init("qiniuSecret", "访问密钥", .secret), .init("qiniuBucket", "存储桶")]) }
      }
      Section("图片处理") {
        NavigationLink("调整尺寸与缩略图") { settingsPage("调整尺寸与缩略图", [
          .init("mustResize", "调整图片大小", .toggle), .init("resizeMaxWidth", "图片最大宽度"),
          .init("generateThumbnails", "生成缩略图", .toggle), .init("thumbnailWebp", "使用 WebP 缩略图", .toggle),
          .init("thumbnailMaxWidth", "缩略图最大宽度"), .init("thumbnailQuality", "缩略图质量"), .init("svgAnimateAllowed", "允许 SVG 动画", .toggle)]) }
        NavigationLink("水印设置") { settingsPage("水印设置", [
          .init("addsWatermarks", "启用水印", .toggle), .init("watermarkPosition", "水印位置", .select(["top-left", "top-right", "bottom-left", "bottom-right", "center", "left", "top", "right", "bottom"])),
          .init("watermarkSizePercent", "宽度百分比"), .init("watermarkOpacity", "不透明度"), .init("watermarkPadding", "边距")]) }
        AdminUploadControl(title: "水印图片", path: "api/fof/watermark", field: "fof-watermark", delete: !settings.string("fof-watermark_path").isEmpty,
          preview: (store.snapshot?.payload.obj("forum").attrs.string("fof-watermarkUrl") ?? "").secureURL) { _ in try await store.reload(account) }
      }
      Section("高级") {
        NavigationLink("编辑器与下载") { settingsPage("编辑器与下载", [
          .init("composerButtonVisiblity", "编辑器文件按钮", .labels(["both": "上传和媒体库", "upload-btn": "仅上传", "media-btn": "仅媒体库"])),
          .init("disableHotlinkProtection", "禁用防盗链", .toggle), .init("disableDownloadLogging", "禁用下载日志", .toggle)]) }
      }
    }.inputForm().navigationTitle("上传设置")
  }
}

private struct AdminMIMEInspection: View {
  @State private var result: JSON = [:]
  var body: some View {
    Form {
      AdminUploadControl(title: "选择要检查的文件", path: "api/fof/upload/inspect-mime", field: "files[]", types: [.item]) { data in
        result = data
      }
      ForEach([("mime_detector", "MIME 检测器"), ("php_mime", "PHP 检测结果"), ("guessed_extension", "推测扩展名"), ("laravel_validation", "验证结果"), ("laravel_validation_error", "验证详情")], id: \.0) { key, title in
        if !result.string(key).isEmpty { LabeledContent(title, value: result.string(key)) }
      }
    }.inputForm().navigationTitle("MIME 检查")
  }
}

private struct UploadRule: Identifiable {
  let id = UUID()
  var pattern = "", adapter = "local", template = "", label = "", slug = ""
  init() {}
  init(_ pattern: String, _ value: Any) {
    self.pattern = pattern
    let data = value as? JSON ?? [:]
    adapter = (value as? String) ?? data.string("adapter")
    template = data.string("template")
    label = data.string("permission_label")
    slug = data.string("permission_slug")
  }
  var permission: String {
    let normalized = (slug.clean.isEmpty ? label : slug).replacingOccurrences(of: "ß", with: "ss")
      .folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX")).lowercased()
      .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
    return normalized.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
  }
  var data: JSON {
    ["adapter": adapter, "template": template, "permission_label": label.clean, "permission_slug": permission]
  }
}

private struct AdminUploadRules: View {
  @EnvironmentObject private var account: Account
  @EnvironmentObject private var store: ForumAdminStore
  @StateObject private var operation = OperationState()
  @State private var rules: [UploadRule] = []
  @State private var loaded = false
  @State private var dirty = false
  private var settings: JSON { store.snapshot?.settings ?? [:] }
  private func options(_ key: String) -> JSON {
    let name = "fof-upload." + key
    return (settings[name] as? JSON) ?? ((try? JSONSerialization.jsonObject(with: Data(settings.string(name).utf8))) as? JSON) ?? [:]
  }
  private var adapters: [String: String] { options("availableUploadMethods") as? [String: String] ?? ["local": "本地"] }
  private var templates: [String: String] {
    options("availableTemplates").mapValues { value in
      let data = value as? JSON ?? [:]
      return data.string("name")
    }
  }
  var body: some View {
    Form {
      Section {
        Text("规则从上到下匹配，首先匹配的规则决定存储和显示方式。").font(.footnote).foregroundStyle(.secondary)
        Button("添加规则") { rules.append(UploadRule()); dirty = true }
      }
      ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
        Section("规则 \(index + 1)") {
          field("MIME 正则表达式", rule, \.pattern)
          field("权限显示名称", rule, \.label)
          field("权限标识", rule, \.slug)
          AdminValueField(field: AdminField("adapter", "存储适配器", .labels(adapters)), value: binding(rule, \.adapter))
          AdminValueField(field: AdminField("template", "帖子显示模板", .labels(templates)), value: binding(rule, \.template))
          HStack {
            Button("上移") { move(index, -1) }.disabled(index == 0)
            Button("下移") { move(index, 1) }.disabled(index == rules.count - 1)
            Spacer()
            Button("移除", role: .destructive) { rules.removeAll { $0.id == rule.id }; dirty = true }
          }.buttonStyle(.borderless)
        }
      }
      Button("保存规则") { operation.run { try await save() } }.disabled(!dirty)
    }.inputForm().navigationTitle("MIME 规则").working(operation)
      .onAppear { if !loaded { load() } }
  }
  private func field(_ title: String, _ rule: UploadRule, _ key: WritableKeyPath<UploadRule, String>) -> some View {
    TextField(title, text: binding(rule, key))
  }
  private func binding(_ rule: UploadRule, _ key: WritableKeyPath<UploadRule, String>) -> Binding<String> {
    Binding(get: { rules.first { $0.id == rule.id }?[keyPath: key] ?? "" }, set: { value in
      if let index = rules.firstIndex(where: { $0.id == rule.id }) { rules[index][keyPath: key] = value; dirty = true }
    })
  }
  private func move(_ index: Int, _ offset: Int) {
    guard rules.indices.contains(index), rules.indices.contains(index + offset) else { return }
    rules.swapAt(index, index + offset); dirty = true
  }
  private func load() {
    let raw = settings.string("fof-upload.mimeTypes")
    let values = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? JSON ?? [:]
    func position(_ key: String) -> String.Index {
      guard let data = try? JSONSerialization.data(withJSONObject: key, options: [.fragmentsAllowed, .withoutEscapingSlashes]) else { return raw.endIndex }
      let encoded = String(decoding: data, as: UTF8.self)
      return raw.range(of: encoded)?.lowerBound ?? raw.range(of: encoded.replacingOccurrences(of: "/", with: "\\/"))?.lowerBound ?? raw.endIndex
    }
    rules = values.keys.sorted { (position($0), $0) < (position($1), $1) }.compactMap { key in values[key].map { UploadRule(key, $0) } }
    loaded = true; dirty = false
  }
  private func save() async throws {
    let patterns = rules.map { $0.pattern.clean }
    guard !patterns.contains(""), Set(patterns).count == patterns.count else { throw TeaError("MIME 表达式必须填写，且不能重复") }
    let slugs = rules.map(\.permission).filter { !$0.isEmpty }
    guard Set(slugs).count == slugs.count else { throw TeaError("权限标识不能重复") }
    func encode(_ value: Any) throws -> String {
      String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes]), as: UTF8.self)
    }
    let entries = try rules.map { try encode($0.pattern.clean) + ":" + encode($0.data) }
    _ = try await account.client.fetch("api/settings", body: ["fof-upload.mimeTypes": "{" + entries.joined(separator: ",") + "}"])
    try await store.reload(account)
    load()
  }
}
