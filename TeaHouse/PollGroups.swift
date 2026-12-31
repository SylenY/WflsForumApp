import SwiftUI

struct PollGroups: View {
  var startComposing = false
  @EnvironmentObject private var account: Account
  @State private var creating = false
  @State private var opened = false
  @State private var revision = 0

  var body: some View {
    Pages(path: "poll_groups", params: ["sort": "-createdAt"], empty: "暂无投票组", revision: revision) { row in
      NavigationLink {
        PollGroupDetails(id: row.id) { revision += 1 }
      } label: {
        Label(row.a.string("name"), systemImage: "rectangle.stack")
      }
    }.navigationTitle("投票组")
      .toolbar {
        if account.permissions.flag("canStartPollGroup") {
          Button { creating = true } label: { Label("新建投票组", systemImage: "plus") }
        }
      }
      .sheet(isPresented: $creating) { PollGroupName { revision += 1 } }
      .task(id: account.permissions.flag("canStartPollGroup")) {
        if startComposing && !opened && account.permissions.flag("canStartPollGroup") {
          opened = true
          creating = true
        }
      }
  }
}

struct PollGroupDetails: View {
  let id: String
  var changed: () -> Void = {}
  @EnvironmentObject private var account: Account
  @Environment(\.dismiss) private var dismiss
  @StateObject private var operation = OperationState()
  @State private var result: Document?
  @State private var editing = false
  @State private var creating = false
  @State private var deleting = false
  private var row: JSON { result?.raw.obj("data") ?? [:] }

  var body: some View {
    Group {
      if let result {
        List {
          let polls = result.related(row, "polls")
          if polls.isEmpty { ContentUnavailableView("暂无组内投票", systemImage: "chart.bar") }
          ForEach(polls, id: \.identifier) { poll in
            NavigationLink {
              PollDirectory(id: poll.identifier)
            } label: {
              VStack(alignment: .leading, spacing: 4) {
                Text(poll.attrs.string("question"))
                if poll.attrs.flag("isDraft") { Text("草稿").font(.caption).foregroundStyle(.secondary) }
              }
            }
          }
        }.refreshable { operation.run { try await load() } }
      } else {
        Button("读取投票组") { operation.run { try await load() } }
      }
    }.navigationTitle(row.attrs.string("name").isEmpty ? "投票组" : row.attrs.string("name"))
      .toolbar {
        if row.attrs.flag("canEdit") || row.attrs.flag("canDelete") {
          Menu {
            if row.attrs.flag("canEdit") {
              if account.permissions.flag("canStartGlobalPolls") {
                Button("在组内发起投票") { creating = true }
              }
              Button("修改组名") { editing = true }
            }
            if row.attrs.flag("canDelete") { Button("删除投票组", role: .destructive) { deleting = true } }
          } label: { Label("管理投票组", systemImage: "ellipsis.circle") }
        }
      }
      .sheet(isPresented: $creating) { NewGlobalPoll(group: id) { operation.run { try await load() } } }
      .sheet(isPresented: $editing) {
        PollGroupName(id: id, initial: row.attrs.string("name")) { changed(); operation.run { try await load() } }
      }
      .confirmationDialog("删除投票组？组内投票将保留。", isPresented: $deleting, titleVisibility: .visible) {
        Button("删除投票组", role: .destructive) {
          operation.run {
            _ = try await account.client.fetch("api/poll_groups/" + id, method: "DELETE")
            changed()
            dismiss()
          }
        }
      }
      .onAppear { operation.run { try await load() } }
      .working(operation)
  }

  private func load() async throws {
    let document = try await Document(account.client.fetch("api/poll_groups/" + id, ["include": "polls"]))
    guard document.raw.obj("data").identifier == id else { throw TeaError("找不到投票组") }
    result = document
  }
}

private struct PollGroupName: View {
  var id: String? = nil
  var initial = ""
  let saved: () -> Void
  @EnvironmentObject private var account: Account
  @Environment(\.dismiss) private var dismiss
  @StateObject private var operation = OperationState()
  @State private var name = ""

  var body: some View {
    NavigationStack {
      Form { TextField("投票组名称", text: $name) }.inputForm()
        .navigationTitle(id == nil ? "新建投票组" : "修改组名")
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("保存") {
              operation.run {
                if let id { try await account.client.patch("poll_groups", id, ["name": name.clean]) }
                else { _ = try await account.client.fetch("api/poll_groups", body: ["data": ["type": "poll_groups", "attributes": ["name": name.clean]]]) }
                saved()
                dismiss()
              }
            }.disabled(name.clean.isEmpty || name.clean == initial)
          }
        }.working(operation).onAppear { name = initial }
    }
    #if os(macOS)
    .frame(minWidth: 410, minHeight: 180)
    #endif
  }
}

struct PollMoveSheet: View {
  let move: (String) async throws -> Void
  @Environment(\.dismiss) private var dismiss
  @StateObject private var operation = OperationState()
  var body: some View {
    NavigationStack {
      Pages(path: "poll_groups", params: [:], empty: "暂无投票组", revision: 0) { row in
        if row.a.flag("canEdit") {
          Button(row.a.string("name")) { operation.run { try await move(row.id); dismiss() } }
        } else { Text(row.a.string("name")).foregroundStyle(.secondary) }
      }.navigationTitle("移动到投票组").toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
      }.working(operation)
    }
    #if os(macOS)
    .frame(minWidth: 430, minHeight: 360)
    #endif
  }
}

struct PollVoterSheet: View {
  let id: String
  @Environment(\.dismiss) private var dismiss
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var voters: [JSON]?
  @State private var result: Document?
  var body: some View {
    NavigationStack {
      Group {
        if let voters, let result {
          List {
            if voters.isEmpty { ContentUnavailableView("暂无投票记录", systemImage: "person.2") }
            ForEach(voters, id: \.identifier) { vote in
              let option = result.resource(vote.relation("option").obj("data"))?.attrs.string("answer") ?? ""
              if let user = result.user(vote) {
                NavigationLink { PublicMember(member: user) } label: { LabeledContent(user.name, value: option) }
              } else { LabeledContent("未知茶友", value: option) }
            }
          }
        } else { Button("读取投票记录") { load() } }
      }.navigationTitle("投票记录").toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
      }.working(operation).onAppear { if voters == nil { load() } }
    }
    #if os(macOS)
    .frame(minWidth: 440, minHeight: 400)
    #endif
  }
  private func load() {
    operation.run {
      let doc = try await Document(account.client.fetch("api/polls/" + id, ["include": "votes.user,votes.option"]))
      let row = doc.raw.obj("data")
      guard row.attrs.flag("canSeeVoters") else { throw TeaError("当前账号无权查看投票人") }
      voters = doc.related(row, "votes"); result = doc
    }
  }
}
