import SwiftUI
import UniformTypeIdentifiers

struct SettingsScreen: View {
    @EnvironmentObject private var store: FlightStore
    @Environment(\.openURL) private var openURL
    @AppStorage("flightlog.appearance") private var appearance = "auto"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "airplane").font(.title.bold()).foregroundStyle(Color.ice)
                            .rotationEffect(.degrees(-32)).frame(width: 58, height: 58)
                            .background(LinearGradient(colors: [Color(hex:"156481"), Color(hex:"0D1D39")],
                                                       startPoint: .topTrailing, endPoint: .bottomLeading),
                                        in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("航迹")).font(.title2.bold())
                            Text("FlightLog  \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(L("{0} 段", "\(store.flights.count)")).foregroundStyle(Color.sky).font(.headline.monospacedDigit())
                    }.padding(.vertical, 6)
                    Picker(L("外观"), selection: $appearance) {
                        Text(L("跟随系统")).tag("auto")
                        Text(L("浅色")).tag("light")
                        Text(L("深色")).tag("dark")
                    }.pickerStyle(.segmented)
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        HStack {
                            Label(L("语言"), systemImage: "globe")
                            Spacer()
                            Text(verbatim: Bundle.main.preferredLocalizations.first == "zh-Hans" ? "简体中文" : "English")
                                .foregroundStyle(.secondary)
                            Image(systemName: "arrow.up.forward").font(.caption)
                        }
                    }
                }
                Section(L("资料库")) {
                    NavigationLink { CarrierChooser() } label: { Label(L("航司与配色"), systemImage: "paintpalette") }
                    NavigationLink { AirportChooser() } label: { Label(L("机场库"), systemImage: "airplane.departure") }
                }
                if store.queryLoadError != nil || store.cloudLoadError != nil {
                    Section {
                        if let issue = store.queryLoadError { Label(issue, systemImage: "exclamationmark.triangle") }
                        if let issue = store.cloudLoadError { Label(issue, systemImage: "exclamationmark.triangle") }
                        Button(L("重新读取服务设置")) { store.loadServices() }
                    } footer: {
                        Text(L("本机航班仍可使用。重新保存对应的服务设置将替换原配置。"))
                    }
                }
                Section(L("服务")) {
                    NavigationLink { KeySettings() } label: {
                        LabeledContent {
                            Text(store.vfKey.isEmpty && store.adbKey.isEmpty ? L("未配置") : L("已配置"))
                        } label: { Label(L("航班查询"), systemImage: "magnifyingglass") }
                    }
                    NavigationLink { SyncSettings() } label: {
                        LabeledContent {
                            if store.syncing { ProgressView() }
                            else { Text(store.config.ready ? (store.syncIssue == nil ? L("已启用") : L("待同步")) : L("未启用")) }
                        } label: { Label(L("GitHub 同步"), systemImage: "arrow.triangle.2.circlepath") }
                    }
                }
                Section {
                    NavigationLink { DataSettings() } label: { Label(L("导入、导出与备份"), systemImage: "externaldrive") }
                } footer: {
                    Text(L("记录保存在本机。启用同步后，航班数据和自定义资料才会同步到指定的 GitHub 私有仓库。"))
                }
            }
            .sheetSurface()
            .navigationTitle(L("设置")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { CloseSheet() } }
        }
    }
}

private struct KeySettings: View {
    @EnvironmentObject private var store: FlightStore
    @State private var vf = ""
    @State private var adb = ""
    @State private var busy: FlightLookup.Provider?
    @State private var usage = (vf: 0, adb: 0, remaining: Optional<String>.none)
    @State private var message = ""
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                tokenField(L("飞常准 MCP Key"), text: $vf)
                testButton(.vf, key: vf)
                LabeledContent(L("本月本机查询"), value: L("{0} 次", "\(usage.vf)"))
                Link(L("获取飞常准密钥"), destination: URL(string: "https://mcp.variflight.com")!)
            } header: { SectionLabel(label: L("飞常准"), symbol: "airplane") }
            footer: { Text(L("优先查询飞常准，可查历史航班，服务商可能按次收费。相同航班和日期的结果在本次运行中缓存 10 分钟。")) }
            Section {
                tokenField("RapidAPI Key", text: $adb)
                testButton(.adb, key: adb)
                LabeledContent(L("本月本机请求"), value: L("{0} 次", "\(usage.adb)"))
                if let left = usage.remaining { LabeledContent(L("上次返回的剩余额度"), value: left) }
                Link(L("AeroDataBox 订阅"), destination: URL(string: "https://rapidapi.com/aerodatabox/api/aerodatabox/pricing")!)
            } header: { SectionLabel(label: "AeroDataBox", symbol: "globe") }
            footer: { Text(L("未配置飞常准或飞常准额度耗尽时，使用此密钥查询近一年的航班。测试连接也可能占用额度。")) }
            Section {
                Button(L("保存密钥")) {
                    do { try store.saveKeys(vf: vf, adb: adb); message = L("密钥已保存到本机钥匙串") }
                    catch { self.error = error.localizedDescription }
                }.disabled(busy != nil)
                if !message.isEmpty { Text(message).foregroundStyle(Color.positive) }
            } footer: { Text(L("密钥不随航班数据导出或同步。清空输入并保存可以移除密钥。")) }
        }
        .sheetSurface().navigationTitle(L("航班查询")).navigationBarTitleDisplayMode(.inline)
        .task { vf = store.vfKey; adb = store.adbKey; usage = await store.lookup.counts() }
        .trouble($error)
    }

    private func testButton(_ provider: FlightLookup.Provider, key: String) -> some View {
        Button {
            busy = provider
            message = ""
            Task {
                defer { busy = nil }
                do {
                    try await store.lookup.probe(provider, key: key.trimmed)
                    message = L(provider.rawValue) + L(" 连接成功")
                } catch { self.error = error.localizedDescription }
                usage = await store.lookup.counts()
            }
        } label: {
            HStack {
                Label(L("测试连接"), systemImage: "antenna.radiowaves.left.and.right")
                if busy == provider { Spacer(); ProgressView() }
            }
        }.disabled(busy != nil || key.trimmed.isEmpty)
    }
}

private func tokenField(_ hint: String, text: Binding<String>) -> some View {
    SecureField(hint, text: text).textInputAutocapitalization(.never).autocorrectionDisabled()
}

private struct SyncSettings: View {
    @EnvironmentObject private var store: FlightStore
    @State private var token = ""
    @State private var repo = ""
    @State private var owner = ""
    @State private var verified: String?
    @State private var missing = false
    @State private var busy = false
    @State private var confirmCreate = false
    @State private var confirmEnable = false
    @State private var error: String?

    private var proposed: CloudConfig {
        var next = store.config
        next.token = token.trimmed
        next.repo = repo.trimmed
        next.owner = owner
        return next
    }

    private var unchanged: Bool { repo.trimmed == store.config.repo && token.trimmed == store.config.token }

    var body: some View {
        Form {
            Section {
                tokenField("GitHub Personal Access Token", text: $token)
                TextField(L("用户名/仓库名"), text: $repo).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button { Task { await connect() } } label: {
                    HStack { Text(L("连接并检查仓库")); Spacer(); if busy { ProgressView() } }
                }.disabled(busy || token.trimmed.isEmpty)
                if let verified, verified == repo {
                    if missing {
                        Button(L("创建私有仓库")) { confirmCreate = true }.disabled(busy)
                    } else { Label(L("{0} · 私有仓库已验证", "\(owner)"), systemImage: "checkmark.shield.fill").foregroundStyle(Color.positive) }
                }
            } header: { SectionLabel(label: L("GitHub 私有仓库"), symbol: "lock.shield") }
            footer: { Text(L("令牌需要目标私有仓库的内容读写权限。仓库名留空时使用当前账号下的 flightlog-data。")) }
            Section {
                Toggle(L("自动同步"), isOn: Binding(get: { store.config.enabled }, set: { enabled in
                    if enabled { confirmEnable = true } else { save(false) }
                }))
                .disabled(busy || (!store.config.enabled && (verified == nil || missing || !unchanged)))
                Button { store.sync() } label: {
                    HStack { Text(L("立即同步")); Spacer(); if store.syncing { ProgressView() } }
                }.disabled(!store.config.ready || store.syncing || !unchanged)
                if let date = store.lastSync {
                    LabeledContent(L("上次同步"), value: date.formatted(date: .abbreviated, time: .shortened))
                }
                if let issue = store.syncIssue { Text(issue).font(.footnote).foregroundStyle(Color.late) }
            } footer: { Text(L("更改后延迟 2.5 秒同步，前台联网失败后自动重试。航班按更新时间合并，删除也会同步到其他设备。")) }
            if !(store.config.token ?? "").isEmpty {
                Button(L("断开连接并清除本机令牌"), role: .destructive) {
                    do { try store.saveCloud(CloudConfig()); token = ""; repo = ""; owner = ""; verified = nil }
                    catch { self.error = error.localizedDescription }
                }.disabled(busy)
            }
        }
        .sheetSurface().navigationTitle(L("GitHub 同步")).navigationBarTitleDisplayMode(.inline)
        .onAppear {
            token = store.config.token ?? ""
            repo = store.config.repo
            owner = store.config.owner
        }
        .onChange(of: token) { _ in verified = nil }
        .onChange(of: repo) { value in if value != verified { verified = nil } }
        .alert(L("创建私有仓库？"), isPresented: $confirmCreate) {
            Button(L("创建")) { Task { await connect(create: true) } }
            Button(L("取消"), role: .cancel) {}
        } message: { Text(repo) }
        .alert(L("启用自动同步？"), isPresented: $confirmEnable) {
            Button(L("启用")) { save(true) }
            Button(L("取消"), role: .cancel) {}
        } message: { Text(L("将与 {0} 合并并同步本机的 {1} 段记录、机场、航司和配色。", "\(repo)", "\(store.flights.count)")) }
        .trouble($error)
    }

    private func save(_ enabled: Bool) {
        var next = store.config
        next.enabled = enabled
        do { try store.saveCloud(next) } catch { self.error = error.localizedDescription }
    }

    private func connect(create: Bool = false) async {
        busy = true
        defer { busy = false }
        let draft = proposed
        do {
            let client = GitHub(config: draft)
            if create { try await client.create(for: owner) }
            let result = try await client.connect()
            guard draft.token == token.trimmed && draft.repo == repo.trimmed else { return }
            owner = result.owner
            repo = result.repo
            missing = !result.exists
            var next = proposed
            next.enabled = unchanged && result.exists && store.config.enabled
            try store.saveCloud(next)
            verified = result.repo
        } catch { self.error = error.localizedDescription }
    }
}

private struct FlightDocument: FileDocument {
    static let xlsx = UTType(filenameExtension: "xlsx") ?? .data
    static var readableContentTypes: [UTType] { [.json, xlsx] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw FlightError(L("文件无效")) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private struct DataSettings: View {
    @EnvironmentObject private var store: FlightStore
    @State private var document: FlightDocument?
    @State private var contentType = UTType.json
    @State private var exporting = false
    @State private var preparing = false
    @State private var importing = false
    @State private var pending: FlightBook?
    @State private var clear = false
    @State private var error: String?
    @State private var message = ""
    @State private var history: [URL] = []

    var body: some View {
        Form {
            Section {
                LabeledContent(L("本机航段"), value: L("{0} 段", "\(store.flights.count)"))
                Button { export(excel: false) } label: { Label(L("导出 JSON 备份"), systemImage: "square.and.arrow.up") }
                Button { export(excel: true) } label: { Label(L("导出 Excel 行程"), systemImage: "tablecells") }
                    .disabled(store.flights.isEmpty)
                Button { importing = true } label: { Label(L("导入 JSON 备份"), systemImage: "square.and.arrow.down") }
                if preparing { ProgressView(L("正在准备文件")) }
                if !message.isEmpty { Text(message).font(.footnote).foregroundStyle(Color.positive) }
            } footer: { Text(L("JSON 包含航班和自定义资料，可供恢复。Excel 适合查看行程，不包含全部字段。")) }
            .disabled(preparing)
            Section {
                DisclosureGroup(L("历史备份（{0}）", "\(history.count)")) {
                    ForEach(history, id: \.self) { url in
                        Button { preview(url) } label: {
                            HStack {
                                Text(dateLabel(url)).font(.subheadline.monospacedDigit())
                                Spacer()
                                Image(systemName: "clock.arrow.circlepath")
                            }
                        }
                    }
                }
            } footer: { Text(L("修改前保留上一个版本，最多保存 40 份。选择备份后可以先确认航段数量。")) }
            Section {
                Button(L("清空航班和自定义资料"), role: .destructive) { clear = true }
            }
        }
        .sheetSurface().navigationTitle(L("数据与备份")).navigationBarTitleDisplayMode(.inline)
        .onAppear { history = store.disk.snapshots() }
        .fileExporter(isPresented: $exporting, document: document, contentType: contentType, defaultFilename: "FlightLog-" + Clock.day()) { result in
            do { _ = try result.get(); message = L("文件已导出") }
            catch { self.error = error.localizedDescription }
            document = nil
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                preview(url)
            } catch { self.error = error.localizedDescription }
        }
        .alert(L("替换本机记录？"), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { data in
            Button(L("替换"), role: .destructive) { replace(data) }
            Button(L("取消"), role: .cancel) {}
        } message: { data in
            Text(L("将用备份中的 {0} 段记录替换本机 {1} 段记录。{2}", "\(data.flights.count)", "\(store.flights.count)", "\(syncNotice)"))
        }
        .alert(L("确定清空全部记录？"), isPresented: $clear) {
            Button(L("清空"), role: .destructive) { replace(FlightBook()) }
            Button(L("取消"), role: .cancel) {}
        } message: { Text(L("将清空 {0} 段航班和自定义资料。{1}", "\(store.flights.count)", "\(syncNotice)")) }
        .trouble($error)
    }

    private var syncNotice: String { store.config.ready ? L("更改将同步到其他设备。") : L("当前版本会保存在历史备份中。") }

    private func dateLabel(_ url: URL) -> String {
        let raw = String(url.lastPathComponent.prefix(19))
        let stamp = String(raw.prefix(10)) + "T" + raw.suffix(8).replacingOccurrences(of: "-", with: ":") + "Z"
        return (try? Date(stamp, strategy: .iso8601))?.formatted(date: .abbreviated, time: .standard) ?? raw
    }

    private func preview(_ url: URL) {
        do { pending = try store.book.importing(Data(contentsOf: url, options: .mappedIfSafe)) }
        catch { self.error = error.localizedDescription }
    }

    private func replace(_ book: FlightBook) {
        do {
            var next = store.book.replacing(with: book)
            next.recalculate(using: store.base)
            try store.commit(next)
            message = next.flights.isEmpty ? L("已清空记录") : L("已恢复 {0} 段航班", "\(next.flights.count)")
            history = store.disk.snapshots()
        } catch { self.error = error.localizedDescription }
    }

    private func export(excel: Bool) {
        preparing = true
        let data = store.book
        Task {
            defer { preparing = false }
            do {
                let bytes = try await Task.detached(priority: .userInitiated) {
                    excel ? try Excel.workbook(data.flights) : try data.exported()
                }.value
                contentType = excel ? FlightDocument.xlsx : .json
                document = FlightDocument(data: bytes)
                exporting = true
            } catch { self.error = error.localizedDescription }
        }
    }
}
