import SwiftUI

struct TopicTagEditor: View {
  @Binding var topic: Topic
  @EnvironmentObject private var account: Account
  @Environment(\.dismiss) private var dismiss
  @StateObject private var operation = OperationState()
  @State private var selected = Set<String>()
  private var available: [Board] {
    let existing = Set(topic.boards.map(\.id))
    let offered = account.boards.filter { $0.taggable || existing.contains($0.id) }
    return offered + topic.boards.filter { entry in !offered.contains(where: { $0.id == entry.id }) }
  }
  private var primary: [Board] { available.filter(\.primary) }
  private var secondary: [Board] { available.filter { !$0.primary } }
  private var primaryMax: Int { limit("maxPrimaryTags", 1) }
  private var secondaryMax: Int { limit("maxSecondaryTags", 100) }
  private var valid: Bool {
    let p = primary.filter { selected.contains($0.id) }.count
    let s = secondary.filter { selected.contains($0.id) }.count
    return p >= limit("minPrimaryTags", 1) && p <= primaryMax && s >= limit("minSecondaryTags", 0) && s <= secondaryMax
  }
  var body: some View {
    NavigationStack {
      Form {
        Section("主要板块") { options(primary, maximum: primaryMax, exclusive: true) }
        if !secondary.isEmpty { Section("附加标签") { options(secondary, maximum: secondaryMax, exclusive: false) } }
        if !valid { Text("请按茶馆要求选择主要板块和附加标签。") .foregroundStyle(.secondary) }
      }.inputForm().navigationTitle("修改标签").working(operation)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) { Button("保存") { operation.run { try await save() } }.disabled(!valid || selected == Set(topic.boards.map(\.id))) }
        }
    }.onAppear { selected = Set(topic.boards.map(\.id)) }
    #if os(macOS)
      .frame(minWidth: 450, minHeight: 450)
    #endif
  }
  private func limit(_ key: String, _ fallback: Int) -> Int { max(0, Int(account.permissions.string(key)) ?? fallback) }
  private func options(_ rows: [Board], maximum: Int, exclusive: Bool) -> some View {
    ForEach(rows) { row in
      Toggle(row.name, isOn: Binding(get: { selected.contains(row.id) }, set: { on in
        if on {
          if exclusive && maximum == 1 { selected.subtract(rows.map(\.id)) }
          selected.insert(row.id)
        } else { selected.remove(row.id) }
      })).disabled(!selected.contains(row.id) && (maximum == 0 || (!(exclusive && maximum == 1) && rows.filter { selected.contains($0.id) }.count >= maximum)))
    }
  }
  private func save() async throws {
    let tags = available.filter { selected.contains($0.id) }.map { ["type": "tags", "id": $0.id] }
    _ = try await account.client.patch("discussions", topic.id, [:], relationships: ["tags": ["data": tags]])
    if let result = try await Document(account.client.fetch("api/discussions/" + topic.id, ["include": "user,tags,firstPost"])).topics.first { topic = result }
    account.revision += 1
    dismiss()
  }
}
