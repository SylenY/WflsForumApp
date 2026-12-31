import SwiftUI
import UniformTypeIdentifiers

struct PollEditor: View {
  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var account: Account
  @Binding var poll: PollDraft?
  let limit: Int
  var commit: ((PollDraft) async throws -> Void)? = nil
  @StateObject private var operation = OperationState()
  @State private var draft = PollDraft()
  @State private var importing = false
  @State private var imageOption: Int?
  @State private var pendingImages: [String: String] = [:]
  private var canUpload: Bool { account.permissions.flag("canUploadPollImages") }
  var body: some View {
    NavigationStack {
      Form {
        Section("问题") {
          TextField("你想问什么？", text: $draft.question, axis: .vertical).lineLimit(1...4)
          TextField("副标题（可选）", text: $draft.subtitle, axis: .vertical).lineLimit(1...4)
          if canUpload || !draft.image.isEmpty { imageControls(option: nil, value: draft.image) }
          if !draft.image.isEmpty { TextField("图片替代文字", text: $draft.imageAlt) }
        }
        Section {
          ForEach(draft.options.indices, id: \.self) { i in
            VStack(alignment: .leading) {
              HStack {
                TextField("选项 \(i + 1)", text: Binding(
                  get: { draft.options.indices.contains(i) ? draft.options[i] : "" },
                  set: { if draft.options.indices.contains(i) { draft.options[i] = $0 } }))
                if draft.options.count > 2 {
                  Button(role: .destructive) { draft.removeOption(i) } label: {
                    Label("移除选项 \(i + 1)", systemImage: "minus.circle").labelStyle(.iconOnly)
                  }.buttonStyle(.borderless)
                }
              }
              if canUpload || draft.optionImages[i] != nil {
                imageControls(option: i, value: draft.optionImages[i] ?? "")
              }
            }
          }
          if draft.options.count < limit { Button("添加选项") { draft.options.append("") } }
        } header: { Text("选项") } footer: { Text("请填写至少两个不同的选项，每项最多 255 字。") }
        Section {
          Stepper("最多可选 \(draft.maximum) 项", value: $draft.maximum, in: 1...draft.options.count)
          Toggle("公开投票人身份", isOn: $draft.shared)
          Toggle("允许修改投票", isOn: $draft.change)
          Toggle("结束前隐藏票数", isOn: $draft.hideVotes)
          Toggle("设置截止时间", isOn: $draft.timed)
          if draft.timed { DatePicker("截止时间", selection: $draft.end) }
        }
        if poll != nil && commit == nil {
          Button("移除投票", role: .destructive) {
            operation.run { await discardUnused(keeping: nil); poll = nil; dismiss() }
          }
        }
      }.inputForm().navigationTitle(commit == nil ? "投票内容" : "编辑投票")
        .disabled(operation.busy)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("取消") { operation.run { await discardUnused(keeping: nil); dismiss() } }.disabled(operation.busy)
          }
          ToolbarItem(placement: .confirmationAction) {
            Button(commit == nil ? "完成" : "保存") {
              operation.run {
                if let commit { try await commit(draft) }
                await discardUnused(keeping: draft)
                poll = draft
                dismiss()
              }
            }.disabled(!draft.valid || operation.busy)
          }
        }
    }.onAppear { draft = poll ?? PollDraft() }
      .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
        let option = imageOption
        operation.run {
          let url = try result.get()
          let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
          let file = try DraftFile(filename: url.lastPathComponent, data: Client.readFile(url, limit: 32 * 1_048_576))
          let route = option == nil ? "pollImage" : "pollOptionImage"
          let response = try await account.client.multipart(file, path: "api/polls/" + route, field: route, mime: mime)
          let name = response.string("fileName")
          guard !name.isEmpty, !name.contains("/"), !name.contains("\\") else { throw TeaError("上传未返回图片文件名") }
          pendingImages[name] = route
          if let option { draft.optionImages[option] = name } else { draft.image = name }
        }
      }
      .working(operation).interactiveDismissDisabled(operation.busy || !pendingImages.isEmpty)
      #if os(macOS)
      .frame(minWidth: 500, minHeight: 580)
      #endif
  }
  @ViewBuilder private func imageControls(option: Int?, value: String) -> some View {
    HStack {
      if canUpload {
        Button {
          imageOption = option; importing = true
        } label: {
          Label(value.isEmpty ? (option == nil ? "添加封面" : "添加选项图片") : "更换图片", systemImage: "photo")
        }.buttonStyle(.borderless)
      }
      if !value.isEmpty {
        Text(URL(string: value)?.lastPathComponent ?? value).lineLimit(1).font(.caption).foregroundStyle(.secondary)
        Button(role: .destructive) {
          if let option { draft.optionImages.removeValue(forKey: option) }
          else { draft.image = ""; draft.imageAlt = "" }
        } label: { Label("移除图片", systemImage: "trash").labelStyle(.iconOnly) }.buttonStyle(.borderless)
      }
    }
  }
  private func discardUnused(keeping draft: PollDraft?) async {
    let retained = draft.map { Set([$0.image] + $0.optionImages.values) } ?? []
    for (name, route) in pendingImages where !retained.contains(name) {
      _ = try? await account.client.fetch("api/polls/\(route)/name/\(name)", method: "DELETE")
    }
    pendingImages = [:]
  }
}
