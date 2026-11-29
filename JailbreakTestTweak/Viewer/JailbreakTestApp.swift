import SwiftUI

struct JBTEvent: Codable, Identifiable {
    let time: Double
    let kind: String
    let value: String
    let action: String
    var id: String { "\(time)-\(kind)-\(value)" }
    var date: Date { Date(timeIntervalSince1970: time) }
}

struct JBTReport: Codable {
    let bundleID: String?
    let mode: String?
    let events: [JBTEvent]?
}

@MainActor
final class ReportModel: ObservableObject {
    @Published var report: JBTReport?
    @Published var error: String?
    @Published var loading = false
    private let endpoint = URL(string: "http://127.0.0.1:38491/report")!

    func refresh() async {
        loading = true
        defer { loading = false }
        do {
            var request = URLRequest(url: endpoint)
            request.timeoutInterval = 3
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            report = try JSONDecoder().decode(JBTReport.self, from: data)
            error = nil
        } catch {
            self.error = "无法连接诊断服务。请确认 DEB 已安装，并启动目标测试 App。"
        }
    }

    func clear() async {
        do {
            var request = URLRequest(url: URL(string: "http://127.0.0.1:38491/clear")!)
            request.httpMethod = "POST"
            request.timeoutInterval = 3
            _ = try await URLSession.shared.data(for: request)
            await refresh()
        } catch {
            self.error = "清空记录失败，请检查诊断服务状态。"
        }
    }

    var isInjected: Bool { report?.events?.contains(where: { $0.kind == "module" }) ?? false }

    var exportURL: URL? {
        guard let report, let data = try? JSONEncoder().encode(report) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("JailbreakTest-report.json")
        do { try data.write(to: url); return url } catch { return nil }
    }

    func count(_ kind: String) -> Int {
        report?.events?.filter { $0.kind == kind }.count ?? 0
    }
}

struct ContentView: View {
    @StateObject private var model = ReportModel()
    private let rows: [(String, String, String)] = [
        ("文件路径检测", "fileExistsAtPath", "folder"),
        ("动态库检测", "dyld_image", "cpu"),
        ("URL Scheme 检测", "canOpenURL", "link"),
        ("环境变量检测", "getenv", "terminal"),
        ("进程信息检测", "sysctl", "list.bullet.rectangle"),
        ("Hook 加载状态", "module", "puzzlepiece.extension")
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Jailbreak Test").font(.title2.bold())
                        Text("目标 BundleID").font(.caption).foregroundStyle(.secondary)
                        Text("com.kuaishou.nebula").font(.system(.subheadline, design: .monospaced))
                        HStack {
                            Circle().fill(model.report == nil ? .orange : .green).frame(width: 9, height: 9)
                            Text(model.report == nil ? "尚未取得注入报告" : "已收到目标进程报告")
                                .font(.subheadline.weight(.medium))
                        }.padding(.top, 5)
                        Text(model.isInjected ? (model.report?.mode ?? "已加载") : "请启动目标 App，等待 Tweak 加载并刷新")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 5)
                }
                Section("检测项目") {
                    ForEach(rows, id: \.1) { row in
                        HStack {
                            Label(row.0, systemImage: row.2)
                            Spacer()
                            Text("\(model.count(row.1)) 条")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
                Section("检测统计") {
                    HStack {
                        Label("总记录", systemImage: "chart.bar")
                        Spacer()
                        Text("\(model.report?.events?.count ?? 0)").monospacedDigit()
                    }
                    HStack {
                        Label("命中记录", systemImage: "checkmark.seal")
                        Spacer()
                        Text("\(model.report?.events?.filter { $0.action == "detected" || $0.action.hasPrefix("simulated") }.count ?? 0)")
                            .monospacedDigit()
                    }
                }
                Section("最近记录") {
                    if let events = model.report?.events?.suffix(30).reversed(), !events.isEmpty {
                        ForEach(Array(events)) { event in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(event.kind).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(event.date, style: .time).font(.caption).foregroundStyle(.secondary)
                                }
                                Text(event.value.isEmpty ? "—" : event.value)
                                    .font(.caption.monospaced()).lineLimit(2)
                                Text(event.action).font(.caption2).foregroundStyle(.secondary)
                            }.padding(.vertical, 3)
                        }
                    } else {
                        Text("暂无记录。启动目标 App 并触发相关检测后，点击刷新。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let error = model.error {
                    Section { Text(error).foregroundStyle(.orange).font(.footnote) }
                }
            }
            .navigationTitle("检测诊断")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("清空") { Task { await model.clear() } }
                        .disabled(model.report?.events?.isEmpty != false)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if let url = model.exportURL {
                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                    }
                    Button { Task { await model.refresh() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }.disabled(model.loading)
                }
            }
            .task {\n                while !Task.isCancelled {\n                    await model.refresh()\n                    try? await Task.sleep(nanoseconds: 2_000_000_000)\n                }\n            }
            .refreshable { await model.refresh() }
        }
    }
}

@main
struct JailbreakTestApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
