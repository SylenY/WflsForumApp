import SwiftUI
import Charts

struct AdminAudit: View {
  @State private var query = ""
  @State private var action = ""
  @State private var actor = ""
  @State private var user = ""
  @State private var discussion = ""
  @State private var ip = ""
  @State private var client = ""
  @State private var ascending = false
  @State private var showFilters = false
  @State private var filters: [String: String] = [:]
  var body: some View {
    Pages(path: "audit", params: filters.merging(["sort": ascending ? "createdAt" : "-createdAt"]) { _, v in v }, empty: "没有匹配的审计记录", revision: 0) { row in
      NavigationLink { Detail(row: row) } label: {
        VStack(alignment: .leading, spacing: 4) {
          Text(row.a.string("action"))
          let name = row.document.related(row.data, "actor").first?.attrs.string("displayName") ?? ""
          Text([name, row.a.string("client")].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline)
          if let date = row.a.string("createdAt").isoDate { Text(date.formatted()).font(.caption).foregroundStyle(.secondary) }
        }
      }
    }.navigationTitle("审计记录").toolbar {
      Button { showFilters = true } label: { Label("筛选", systemImage: "line.3.horizontal.decrease.circle") }
    }.sheet(isPresented: $showFilters) {
      NavigationStack {
        Form {
          TextField("关键字", text: $query)
          TextField("操作类型", text: $action)
          TextField("操作者 ID 或用户名", text: $actor)
          TextField("目标茶友 ID 或用户名", text: $user)
          TextField("讨论 ID", text: $discussion)
          TextField("IP 地址", text: $ip)
          TextField("客户端", text: $client)
          Toggle("最早的记录在前", isOn: $ascending)
        }.inputForm().navigationTitle("筛选审计记录").toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("关闭") { showFilters = false } }
          ToolbarItem(placement: .confirmationAction) {
            Button("应用") {
              filters = ["q": query, "action": action, "actor": actor, "user": user, "discussion": discussion, "ip": ip, "client": client]
                .reduce(into: [:]) { if !$1.value.clean.isEmpty { $0["filter[\($1.key)]"] = $1.value.clean } }
              showFilters = false
            }
          }
        }
      }.frame(idealWidth: 480, idealHeight: 420)
    }
  }
  struct Detail: View {
    let row: PageRow
    var body: some View {
      Form {
        Section("操作") {
          LabeledContent("类型", value: row.a.string("action"))
          LabeledContent("客户端", value: row.a.string("client"))
          if let date = row.a.string("createdAt").isoDate { LabeledContent("时间", value: date.formatted()) }
          if !row.a.string("ipAddress").isEmpty { LabeledContent("IP 地址", value: row.a.string("ipAddress")) }
        }
        Section("相关内容") {
          ForEach(["actor", "user"], id: \.self) { key in
            if let item = row.document.related(row.data, key).first {
              NavigationLink(key == "actor" ? "操作者 · " + item.attrs.string("displayName") : "目标茶友 · " + item.attrs.string("displayName")) { RoutedRecord(key: item.string("id"), member: true) }
            }
          }
          ForEach(["discussion", "newDiscussion"], id: \.self) { key in
            if let item = row.document.related(row.data, key).first {
              NavigationLink(item.attrs.string("title")) { RoutedRecord(key: item.string("id")) }
            }
          }
        }
        if let payload = row.a["payload"], let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]) {
          Section("详细数据") { Text(String(decoding: data, as: UTF8.self)).font(.caption.monospaced()).textSelection(.enabled) }
        }
      }.inputForm().navigationTitle("审计详情")
    }
  }
}

struct AdminStatistics: View {
  @EnvironmentObject private var account: Account
  @StateObject private var operation = OperationState()
  @State private var lifetime: JSON = [:]
  @State private var series: [Point] = []
  @State private var model = ""
  @State private var period = "7"
  @State private var start = Calendar.current.date(byAdding: .day, value: -7, to: .now) ?? .now
  @State private var end = Date.now
  private struct Point: Identifiable { let id: Date; let value: Int; let previous: Bool }
  private let labels = ["users": "茶友", "discussions": "讨论", "posts": "帖子"]
  var body: some View {
    Form {
      Section("累计统计") {
        ForEach(lifetime.keys.sorted(), id: \.self) { key in LabeledContent(labels[key] ?? key, value: lifetime.string(key)) }
        Button("刷新统计") { operation.run { try await reload() } }
      }
      if !lifetime.isEmpty {
        Section("筛选") {
          Picker("指标", selection: $model) { ForEach(lifetime.keys.sorted(), id: \.self) { Text(labels[$0] ?? $0).tag($0) } }
          Picker("周期", selection: $period) {
            Text("最近 24 小时").tag("1"); Text("最近 7 天").tag("7"); Text("最近 30 天").tag("30"); Text("最近一年").tag("365"); Text("自选日期").tag("custom")
          }
          if period == "custom" {
            DatePicker("起始日期", selection: $start, displayedComponents: .date)
            DatePicker("截止日期", selection: $end, displayedComponents: .date)
          }
          Button("查看趋势") { operation.run { try await loadSeries() } }.disabled(period == "custom" && start > end)
        }
        if !series.isEmpty {
          Section("最近一次查询") {
            LabeledContent("本期", value: series.filter { !$0.previous }.map(\.value).reduce(0, +).formatted())
            LabeledContent("上期", value: series.filter(\.previous).map(\.value).reduce(0, +).formatted())
            Chart(series) { point in BarMark(x: .value("日期", point.id), y: .value("数量", point.value)).foregroundStyle(by: .value("周期", point.previous ? "上期" : "本期")) }
              .frame(minHeight: 180)
          }
        }
      }
    }.inputForm().navigationTitle("站点统计").working(operation).onAppear { if lifetime.isEmpty { operation.run { try await reload() } } }
  }
  private func reload() async throws {
    lifetime = try await account.client.fetch("api/statistics", ["period": "lifetime"])
    if lifetime[model] == nil { model = lifetime.keys.sorted().first ?? "" }
    if !model.isEmpty { try await loadSeries() }
  }
  private func loadSeries() async throws {
    let calendar = Calendar.current
    let finish = period == "custom" ? calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end)) ?? end : .now
    let begin = period == "custom" ? calendar.startOfDay(for: start) : calendar.date(byAdding: .day, value: -(Int(period) ?? 7), to: finish) ?? start
    let response = try await account.client.fetch("api/statistics", ["model": model, "period": "custom", "dateRange[start]": String(Int(begin.timeIntervalSince1970)), "dateRange[end]": String(Int(finish.timeIntervalSince1970))])
    series = response.compactMap { key, value -> Point? in
      guard let stamp = Double(key), let n = value as? Int else { return nil }
      let date = Date(timeIntervalSince1970: stamp)
      return Point(id: date, value: n, previous: date < begin)
    }.sorted { $0.id < $1.id }
  }
}
