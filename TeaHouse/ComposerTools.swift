import SwiftUI

#if os(macOS)
struct ComposerEditor: View {
  @Binding var text: String
  @Binding var command: ComposerEdit?
  var body: some View {
    if #available(macOS 15, *) {
      SelectableComposer(text: $text, command: $command)
    } else {
      TextEditor(text: $text).onChange(of: command) { _, next in
        guard let next else { return }
        text += next.insertText(selection: "", startOfLine: text.isEmpty || text.hasSuffix("\n"))
        command = nil
      }
    }
  }
}

@available(macOS 15, *)
private struct SelectableComposer: View {
  @Binding var text: String
  @Binding var command: ComposerEdit?
  @State private var selection: TextSelection?
  var body: some View {
    TextEditor(text: $text, selection: $selection)
      .onChange(of: command) { _, next in
        guard let next else { return }
        let range: Range<String.Index>
        if let selection, case .selection(let current) = selection.indices { range = current }
        else { range = text.endIndex..<text.endIndex }
        let offset = text.distance(from: text.startIndex, to: range.lowerBound)
        let input = next.insertText(selection: String(text[range]), startOfLine: range.lowerBound == text.startIndex || text[text.index(before: range.lowerBound)] == "\n")
        text.replaceSubrange(range, with: input)
        let cursor = text.index(text.startIndex, offsetBy: min(text.count, offset + input.count))
        selection = TextSelection(insertionPoint: cursor)
        command = nil
      }
  }
}

#endif

struct ComposerEdit: Equatable {
  let id = UUID()
  let prefix: String
  var suffix = ""
  var sample = ""
  var line = false
  func insertText(selection: String, startOfLine: Bool) -> String {
    (line && !startOfLine ? "\n" : "") + prefix + (selection.isEmpty ? sample : selection) + suffix
  }
}

struct ComposerMentions: View {
  let insert: (String) -> Void
  @EnvironmentObject private var account: Account
  @Environment(\.dismiss) private var dismiss
  @State private var search = ""
  @State private var scope = "users"
  @State private var canMentionGroups = false
  var body: some View {
    NavigationStack {
      VStack(spacing: 5) {
        Picker("范围", selection: $scope) {
          Text("茶友").tag("users")
          if canMentionGroups { Text("用户组").tag("groups") }
          Text("板块").tag("tags")
        }.pickerStyle(.segmented).padding(.horizontal)
        TextField("搜索提及对象", text: $search).textFieldStyle(.roundedBorder).padding(.horizontal)
        switch scope {
        case "tags":
          List(account.boards.filter { search.clean.isEmpty || $0.name.localizedCaseInsensitiveContains(search.clean) }) { board in
            Button(board.name) { choose("#" + board.slug) }
          }
        case "groups":
          Pages(path: "groups", params: [:], empty: "暂无用户组", revision: 0) { row in
            let name = row.a.string("namePlural")
            if search.clean.isEmpty || name.localizedCaseInsensitiveContains(search.clean) {
              Button(name) { choose("@\"" + cleaned(name) + "\"#g" + row.id) }
            }
          }
        default:
          if search.clean.isEmpty {
            ContentUnavailableView("输入昵称搜索茶友", systemImage: "person.crop.circle.badge.questionmark")
          } else {
            Pages(path: "users", params: ["filter[q]": search.clean], empty: "没有符合条件的茶友", revision: 0) { row in
              let member = Member(row.data)
              Button { choose("@\"" + cleaned(member.name) + "\"#" + row.id) } label: {
                HStack { Avatar(member: member); Text(member.name) }
              }
            }
          }
        }
      }.task {
        guard let member = account.member else { return }
        canMentionGroups = (try? await account.client.fetch("api/users/" + member.id).obj("data").attrs.flag("canMentionGroups")) == true
      }.navigationTitle("插入提及")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
    }
    #if os(macOS)
      .frame(minWidth: 440, minHeight: 425)
    #endif
  }
  private func cleaned(_ name: String) -> String { name.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "\n", with: " ") }
  private func choose(_ value: String) { insert(value + " "); dismiss() }
}
