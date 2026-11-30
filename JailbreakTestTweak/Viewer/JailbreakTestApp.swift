import SwiftUI
import Foundation
import UIKit

struct JBTEvent: Codable, Identifiable {
    let time: Double
    let kind: String
    let value: String
    let action: String
    var id: String { "\(time)-\(kind)-\(value)-\(action)" }
    var date: Date { Date(timeIntervalSince1970: time) }
}
struct JBTReport: Codable {
    let bundleID: String?
    let mode: String?
    let events: [JBTEvent]?
}
private struct JBTModeResponse: Codable { let enabled: Bool }

@MainActor
final class ReportModel: ObservableObject {
    @Published var report: JBTReport?
    @Published var error: String?
    @Published var loading = false
    @Published var hooksEnabled = false
    @Published var modeMessage: String?
    @Published var exportError: String?

    private let endpoint = URL(string: "http://127.0.0.1:38491/report")!
    private let modeEndpoint = URL(string: "http://127.0.0.1:38491/mode")!
    private let clearEndpoint = URL(string: "http://127.0.0.1:38491/clear")!

    var hasModuleEvent: Bool {
        report?.events?.contains(where: { $0.kind == "module" }) ?? false
    }
    var hasHookActivity: Bool {
        !(report?.events?.isEmpty ?? true)
    }
    var hookStatusText: String {
        if hasModuleEvent { return "目标进程 Hook 加载报告已收到" }
        if hasHookActivity { return "已收到 Hook 活动记录（加载记录已滚出最近列表）" }
        return "等待目标 App 上报"
    }
    var hookStatusColor: Color {
        if hasModuleEvent { return .green }
        if hasHookActivity { return .blue }
        return .orange
    }
    var hitCount: Int {
        report?.events?.filter {
            $0.action == "detected" || $0.action.hasPrefix("simulated")
        }.count ?? 0
    }
    var simulatedCount: Int {
        report?.events?.filter { $0.action.hasPrefix("simulated") }.count ?? 0
    }
    var directlyDetectedCount: Int {
        report?.events?.filter { $0.action == "detected" }.count ?? 0
    }
    var observationCount: Int {
        report?.events?.filter { $0.action.hasPrefix("observed") }.count ?? 0
    }
    var modeTitle: String {
        switch report?.mode {
        case "test-hooks-enabled": return "模拟隐藏模式"
        case "observe-only": return "观察模式"
        default: return "等待目标进程报告"
        }
    }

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
            var modeRequest = URLRequest(url: modeEndpoint)
            modeRequest.timeoutInterval = 3
            let (modeData, modeResponse) = try await URLSession.shared.data(for: modeRequest)
            guard (modeResponse as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            hooksEnabled = try JSONDecoder().decode(JBTModeResponse.self, from: modeData).enabled
            error = nil
        } catch {
            self.error = "无法连接本机诊断服务（\(error.localizedDescription)）。请查看 /var/mobile/Library/Logs/JailbreakTestTweak/install.log。"
        }
    }

    func setMode(_ enabled: Bool) async {
        let previousValue = hooksEnabled
        modeMessage = "正在保存设置…"
        do {
            var request = URLRequest(url: modeEndpoint)
            request.httpMethod = "POST"
            request.timeoutInterval = 3
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("{\"enabled\":\(enabled ? "true" : "false")}".utf8)
            let (_, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            hooksEnabled = enabled
            modeMessage = "设置已保存。完全退出并重新启动目标 App 后生效。"
        } catch {
            hooksEnabled = previousValue
            modeMessage = "后台服务未响应，设置未更改（\(error.localizedDescription)）。"
            self.error = modeMessage
        }
    }

    func clear() async {
        do {
            var request = URLRequest(url: clearEndpoint)
            request.httpMethod = "POST"
            request.timeoutInterval = 3
            let (_, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            await refresh()
        } catch {
            self.error = "清空记录失败，请检查诊断服务状态。"
        }
    }

    func makeExportURL() -> URL? {
        guard let report else {
            exportError = "当前没有诊断报告可导出。先启动目标 App 并触发检测。"
            return nil
        }
        do {
            let data = try JSONEncoder().encode(report)
            let directory = FileManager.default.temporaryDirectory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("JBT-diagnostic-report.json")
            try data.write(to: url, options: .atomic)
            exportError = nil
            return url
        } catch {
            exportError = "报告文件生成失败：\(error.localizedDescription)"
            return nil
        }
    }

    func count(_ kinds: [String]) -> Int {
        let events = report?.events ?? []
        let matches = events.filter { kinds.contains($0.kind) }.count
        if kinds == ["module"] && matches == 0 && !events.isEmpty { return 1 }
        return matches
    }
    func events(for kinds: [String]) -> [JBTEvent] {
        (report?.events ?? []).filter { kinds.contains($0.kind) }.sorted { $0.time > $1.time }
    }
    func actionText(_ action: String) -> String {
        if action.hasPrefix("simulated") { return "已模拟隐藏" }
        switch action {
        case "detected": return "发现越狱特征"
        case "observed": return "已观察"
        case "observed-size-query": return "观察进程查询"
        case "observed-process-list": return "观察进程列表"
        case "simulated-process-list": return "已过滤进程列表"
        default: return action
        }
    }
}

struct ContentView: View {
    @StateObject private var model = ReportModel()
    @State private var exportURL: URL?
    @State private var showingShareSheet = false
    private let rows: [(String, [String], String)] = [
        ("文件路径检测", ["fileExistsAtPath", "contentsOfDirectoryAtPath", "contentsOfDirectoryAtURL", "attributesOfItemAtPath", "attributesOfItemAtURL", "access", "stat", "lstat", "fopen", "open", "openat", "readlink", "readlinkat", "realpath", "faccessat", "fstatat", "statfs", "fstatfs", "getattrlist", "opendir", "readdir"], "folder"),
        ("动态库检测", ["dyld_image", "dyld_image_count", "dyld_image_header", "dyld_image_slide", "objc_copyImageNames", "class_getImageName", "objc_copyClassNamesForImage"], "cpu"),
        ("URL Scheme 检测", ["canOpenURL"], "link"),
        ("环境变量检测", ["getenv", "processInfo.environment"], "terminal"),
        ("进程枚举检测", ["sysctl"], "list.bullet.rectangle"),
        ("Hook 加载状态", ["module"], "puzzlepiece.extension")
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("越狱环境检测").font(.title2.bold())
                        Text("目标 Bundle ID").font(.caption).foregroundStyle(.secondary)
                        Text("com.kuaishou.nebula").font(.system(.subheadline, design: .monospaced))
                        HStack(spacing: 8) {
                            Circle().fill(model.hookStatusColor).frame(width: 9, height: 9)
                            Text(model.hookStatusText).font(.subheadline.weight(.medium))
                        }.padding(.top, 5)
                        Text(model.modeTitle).font(.caption).foregroundStyle(.secondary)
                        if let error = model.error {
                            Text(error).font(.footnote).foregroundStyle(.orange).padding(.top, 2)
                        }
                    }.padding(.vertical, 5)
                }
                Section("测试模式") {
                    Toggle("启用模拟隐藏", isOn: Binding(
                        get: { model.hooksEnabled },
                        set: { value in Task { await model.setMode(value) } }
                    ))
                    Text("关闭时只记录检测结果；开启后，指定测试 Hook 会在目标 App 进程内返回模拟结果。切换后必须完全退出并重新启动目标 App。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let message = model.modeMessage {
                        Text(message).font(.footnote).foregroundStyle(.orange)
                    }
                }
                Section("检测项目") {
                    ForEach(rows, id: \.0) { row in
                        NavigationLink {
                            EventDetailView(title: row.0, events: model.events(for: row.1), actionText: model.actionText)
                        } label: {
                            HStack {
                                Label(row.0, systemImage: row.2)
                                Spacer()
                                Text("\(model.count(row.1)) 条").monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("检测统计") {
                    Button {
                        if let url = model.makeExportURL() {
                            exportURL = url
                            showingShareSheet = true
                        }
                    } label: {
                        Label("导出诊断报告", systemImage: "square.and.arrow.up")
                    }
                    if let exportError = model.exportError {
                        Text(exportError).font(.footnote).foregroundStyle(.orange)
                    }
                    HStack {
                        Label("总记录", systemImage: "chart.bar")
                        Spacer()
                        Text("\(model.report?.events?.count ?? 0)").monospacedDigit()
                    }
                    HStack {
                        Label("探测命中", systemImage: "checkmark.seal")
                        Spacer()
                        Text("\(model.hitCount)").monospacedDigit()
                    }
                    HStack {
                        Label("已模拟返回", systemImage: "eye.slash")
                        Spacer()
                        Text("\(model.simulatedCount)").monospacedDigit()
                    }
                    HStack {
                        Label("未模拟检测", systemImage: "exclamationmark.triangle")
                        Spacer()
                        Text("\(model.directlyDetectedCount)").monospacedDigit()
                    }
                    HStack {
                        Label("仅观察", systemImage: "waveform.path")
                        Spacer()
                        Text("\(model.observationCount)").monospacedDigit()
                    }
                    Text("探测命中表示目标调用过相关接口；“已模拟返回”表示 JBT 已对该次调用返回模拟结果，不表示目标实际检测成功。诊断服务保留最近最多 10000 条记录。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("最近记录") {
                    let events = Array((model.report?.events ?? []).suffix(30).reversed())
                    if events.isEmpty {
                        Text("暂无记录。启动目标测试 App 并触发相关检测后，记录会自动刷新。")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        ForEach(events) { event in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(event.kind).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(event.date, style: .time).font(.caption).foregroundStyle(.secondary)
                                }
                                Text(event.value.isEmpty ? "—" : event.value)
                                    .font(.caption.monospaced()).lineLimit(3)
                                Text(model.actionText(event.action)).font(.caption2).foregroundStyle(.secondary)
                            }.padding(.vertical, 3)
                        }
                    }
                }
            }
            .navigationTitle("检测诊断")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("清空") { Task { await model.clear() } }
                        .disabled(model.report?.events?.isEmpty != false)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { Task { await model.refresh() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }.disabled(model.loading)
                }
            }
            .task {
                while !Task.isCancelled {
                    await model.refresh()
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
            .refreshable { await model.refresh() }
            .sheet(isPresented: $showingShareSheet, onDismiss: { exportURL = nil }) {
                if let exportURL {
                    ActivityView(activityItems: [exportURL])
                }
            }
        }
    }
}

private struct EventDetailView: View {
    let title: String
    let events: [JBTEvent]
    let actionText: (String) -> String

    var body: some View {
        List {
            if events.isEmpty {
                Text("暂无该类记录。启动目标 App 并触发对应检测后，这里会显示完整路径或参数。")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                ForEach(events) { event in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(event.kind).font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(event.date, style: .time).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(event.value.isEmpty ? "—" : event.value)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(actionText(event.action)).font(.caption2).foregroundStyle(.secondary)
                    }.padding(.vertical, 4)
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = controller.view
            popover.sourceRect = CGRect(x: controller.view.bounds.midX, y: controller.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

@main
struct JailbreakTestApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}
