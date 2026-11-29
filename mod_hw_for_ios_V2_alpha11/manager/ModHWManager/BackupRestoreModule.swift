import SwiftUI

struct BackupRestoreModule: View {
    let installedApps: [CoreApp]
    let backups: [BackupRecord]
    let backupsStatus: String
    let helperPaired: Bool
    let isBusy: Bool
    let result: String
    @Binding var selectedBundleID: String
    @Binding var selectedArchive: String
    let onRefresh: () -> Void
    let onBackup: () -> Void
    let onVerify: () -> Void
    let onRestore: () -> Void

    @State private var confirmRestore = false

    private var selectedBackup: BackupRecord? {
        backups.first { $0.archive == selectedArchive }
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.025, green: 0.075, blue: 0.19), Color(red: 0.035, green: 0.16, blue: 0.36), Color(red: 0.055, green: 0.29, blue: 0.58)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ).ignoresSafeArea()

            ScrollView {
                VStack(spacing: 16) {
                    hero
                    card {
                        VStack(alignment: .leading, spacing: 13) {
                            Text("目标应用").font(.headline)
                            appPicker
                            Text("备份仅包含 App 私有数据容器，不包含 Keychain、App Groups、共享容器、系统数据库或云端数据。")
                                .font(.footnote).foregroundStyle(.secondary)
                            Button(isBusy ? "正在创建备份…" : "立即备份所选应用", action: onBackup)
                                .buttonStyle(.borderedProminent)
                                .frame(maxWidth: .infinity)
                                .disabled(!helperPaired || isBusy || selectedBundleID.isEmpty)
                        }
                    }

                    card {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("备份列表").font(.headline)
                                Spacer()
                                Text("\(backups.count) 个").font(.caption).foregroundStyle(.secondary)
                                Button("刷新", action: onRefresh).font(.caption)
                            }
                            Text(backupsStatus).font(.footnote).foregroundStyle(.secondary)
                            if backups.isEmpty {
                                Text("暂无备份。选择应用后点击“立即备份所选应用”。")
                                    .font(.footnote).foregroundStyle(.secondary)
                            } else {
                                ForEach(backups) { backup in
                                    Button {
                                        selectedBundleID = backup.bundleIdentifier
                                        selectedArchive = backup.archive
                                    } label: {
                                        HStack(alignment: .top, spacing: 10) {
                                            Image(systemName: selectedArchive == backup.archive ? "largecircle.fill.circle" : "circle")
                                                .foregroundStyle(selectedArchive == backup.archive ? .blue : .secondary)
                                            VStack(alignment: .leading, spacing: 5) {
                                                Text(backup.bundleIdentifier).font(.subheadline.weight(.semibold))
                                                Text(backup.archive).font(.caption.monospaced()).textSelection(.enabled)
                                                HStack {
                                                    Text(backup.createdAt)
                                                    Spacer()
                                                    Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: backup.sizeBytes), countStyle: .file))
                                                }.font(.caption2).foregroundStyle(.secondary)
                                                Text("SHA-256：\(backup.sha256)")
                                                    .font(.caption2.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                                            }
                                            Spacer(minLength: 0)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.vertical, 6)
                                    if backup.id != backups.last?.id { Divider() }
                                }
                            }
                        }
                    }

                    card {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("校验与还原").font(.headline)
                            if let selectedBackup {
                                Label("已选择：\(selectedBackup.bundleIdentifier)", systemImage: "checkmark.circle.fill")
                                    .font(.footnote).foregroundStyle(.blue)
                                Text(selectedBackup.archive).font(.caption.monospaced()).textSelection(.enabled)
                            } else {
                                Text("请从上方列表选择一条备份。")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            Button(isBusy ? "正在校验…" : "校验所选备份", action: onVerify)
                                .buttonStyle(.bordered).frame(maxWidth: .infinity)
                                .disabled(!helperPaired || isBusy || selectedArchive.isEmpty)
                            Button(isBusy ? "正在还原…" : "还原所选备份") { confirmRestore = true }
                                .buttonStyle(.borderedProminent).tint(.orange).frame(maxWidth: .infinity)
                                .disabled(!helperPaired || isBusy || selectedBackup == nil)
                            Text("还原会替换目标 App 当前的本地数据。执行前会再次校验备份，并创建还原前回滚快照。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }

                    card {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("执行结果").font(.headline)
                            if isBusy { ProgressView("正在等待权限助手完成操作…") }
                            Text(result.isEmpty ? "尚无备份操作记录。" : result)
                                .font(.footnote.monospaced()).textSelection(.enabled)
                        }
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("备份与还原")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .confirmationDialog("确认还原应用数据？", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("确认还原 \(selectedBackup?.bundleIdentifier ?? "所选应用")", role: .destructive, action: onRestore)
            Button("取消", role: .cancel) {}
        } message: {
            Text("将用所选归档替换此 App 当前本地数据；还原前会校验归档并保留回滚快照。")
        }
    }

    private var appPicker: some View {
        Group {
            if installedApps.isEmpty {
                TextField("Bundle ID", text: $selectedBundleID)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .font(.footnote.monospaced())
            } else {
                Picker("选择目标应用", selection: $selectedBundleID) {
                    Text("请选择应用").tag("")
                    ForEach(installedApps) { app in
                        Text(app.name).tag(app.bundleIdentifier)
                    }
                }
            }
        }
    }

    private var hero: some View {
        HStack(spacing: 16) {
            Image(systemName: "externaldrive.badge.timemachine")
                .font(.system(size: 38, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 78, height: 78).background(.white.opacity(0.16))
                .clipShape(RoundedRectangle(cornerRadius: 24))
            VStack(alignment: .leading, spacing: 7) {
                Text("应用数据备份").font(.title2.bold()).foregroundStyle(.white)
                Text("创建、校验并安全恢复").font(.subheadline).foregroundStyle(.white.opacity(0.88))
            }
            Spacer(minLength: 0)
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [.blue, .blue.opacity(0.62), Color(red: 0.06, green: 0.31, blue: 0.65)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content().padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.96))
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .shadow(color: .black.opacity(0.10), radius: 12, y: 5)
    }
}
