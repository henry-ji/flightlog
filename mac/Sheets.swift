import SwiftUI

struct Editor: View {
    @EnvironmentObject var store: FlightStore
    @Environment(\.dismiss) var dismiss
    @State var draft: Flight
    @State private var problem = ""
    @State private var confirm = false
    @State private var searching = false
    var editing: Bool { store.flights.contains { $0.id == draft.id } }
    var body: some View {
        VStack {
            Form {
                Section {
                    TextField(L("日期") + "  YYYY-MM-DD", text: $draft.date)
                    TextField(L("航班号"), text: $draft.num)
                    TextField(T("航司代码", "Airline code"), text: $draft.airline)
                    Button(T("查询航班", "Look up flight")) {
                        searching = true
                        Task {
                            defer { searching = false }
                            do {
                                let found = try await store.lookup.flight(
                                    draft.num.compactCode, date: draft.date, vf: store.vfKey, adbKey: store.adbKey
                                ).flight
                                draft.dep = found.dep
                                draft.arr = found.arr
                                draft.airline = found.airline
                                draft.depTime = found.depTime
                                draft.arrTime = found.arrTime
                                draft.depTimeAct = found.depTimeAct
                                draft.arrTimeAct = found.arrTimeAct
                                draft.aircraft = found.aircraft
                                draft.reg = found.reg
                                problem = ""
                            } catch { problem = error.localizedDescription }
                        }
                    }.disabled(searching)
                }
                Section {
                    TextField(T("出发机场", "From") + " · IATA", text: $draft.dep)
                    TextField(T("到达机场", "To") + " · IATA", text: $draft.arr)
                    TextField(T("计划起飞", "Departure") + "  HH:mm", text: $draft.depTime)
                    TextField(T("计划到达", "Arrival") + "  HH:mm", text: $draft.arrTime)
                    TextField(T("实际起飞", "Actual departure"), text: $draft.depTimeAct)
                    TextField(T("实际到达", "Actual arrival"), text: $draft.arrTimeAct)
                }
                Section {
                    TextField(L("机型"), text: $draft.aircraft)
                    TextField(L("机号"), text: $draft.reg)
                    TextField(L("座位"), text: $draft.seat)
                    Picker(L("舱位"), selection: $draft.cabin) {
                        let names = ["经济舱", "超级经济舱", "商务舱", "头等舱"]
                        if !names.contains(draft.cabin) { Text(draft.cabin).tag(draft.cabin) }
                        ForEach(names, id: \.self) { Text(L($0)).tag($0) }
                    }
                    TextField(L("备注"), text: $draft.note)
                }
            }.formStyle(.grouped)
            if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
            HStack {
                if editing {
                    Button(L("删除"), role: .destructive) { confirm = true }
                        .confirmationDialog(L("删除"), isPresented: $confirm) {
                            Button(L("删除"), role: .destructive) {
                                do {
                                    try store.remove(draft)
                                    dismiss()
                                } catch { problem = error.localizedDescription }
                            }
                        }
                }
                Spacer()
                Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("保存")) {
                    draft.dep = draft.dep.compactCode
                    draft.arr = draft.arr.compactCode
                    if draft.airline.isEmpty { draft.airline = String(draft.num.compactCode.prefix(2)) }
                    do {
                        _ = try store.save(draft, editing: editing, originalStamp: draft.updatedAt)
                        dismiss()
                    } catch { problem = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(searching)
            }.padding()
        }.frame(width: 490, height: 560)
    }
}

struct Preferences: View {
    @EnvironmentObject var store: FlightStore
    @AppStorage("theme") var theme = 0
    @State var account = CloudConfig()
    @State var token = ""
    @State var vf = ""
    @State var adb = ""
    @State var message = ""
    @State var pending: FlightBook?
    @AppStorage("preferredLanguage") private var language = "auto"

    func export(_ excel: Bool) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = excel ? "FlightLog.xlsx" : "FlightLog.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try (excel ? Excel.workbook(store.flights) : store.book.exported()).write(to: url, options: .atomic)
        } catch { message = error.localizedDescription }
    }
    var body: some View {
        Form {
            Picker(T("语言", "Language"), selection: $language) {
                Text(T("跟随系统", "System")).tag("auto")
                Text("简体中文").tag("zh-Hans")
                Text("English").tag("en")
            }.pickerStyle(.segmented).onChange(of: language) {
                let defaults = UserDefaults.standard
                if language == "auto" {
                    defaults.removeObject(forKey: "AppleLanguages")
                } else {
                    defaults.set([language], forKey: "AppleLanguages")
                }
                message = T("重新打开应用后语言生效", "Relaunch FlightLog to apply your language.")
            }
            Picker(T("外观", "Appearance"), selection: $theme) {
                Text(T("跟随系统", "System")).tag(0)
                Text(T("浅色", "Light")).tag(1)
                Text(T("深色", "Dark")).tag(2)
            }.pickerStyle(.segmented)
            Section("GitHub") {
                TextField("owner/repository", text: $account.repo)
                SecureField("Token", text: $token)
                Toggle(T("自动同步", "Auto sync"), isOn: $account.enabled)
                if let issue = store.syncIssue { Text(issue).foregroundStyle(.red) }
            }
            Section {
                SecureField("VariFlight", text: $vf)
                SecureField("AeroDataBox", text: $adb)
                Button(L("保存")) {
                    do {
                        account.token = token
                        try store.saveKeys(vf: vf, adb: adb)
                        try store.saveCloud(account)
                        message = T("已保存", "Saved")
                    } catch { message = error.localizedDescription }
                }
            }
            Section {
                HStack {
                    Button(T("导入 JSON", "Import JSON")) {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [.json]
                        guard panel.runModal() == .OK, let url = panel.url else { return }
                        do { pending = try store.book.importing(Data(contentsOf: url)) } catch {
                            message = error.localizedDescription
                        }
                    }
                    Button(T("导出 JSON", "Export JSON")) { export(false) }
                    Button(T("导出 Excel", "Export Excel")) { export(true) }
                    Button(T("备份", "Backups")) { NSWorkspace.shared.open(store.disk.folder) }
                }
            }
            Text(message)
        }.formStyle(.grouped).frame(width: 510, height: 540)
            .onAppear {
                account = store.config
                token = account.token ?? ""
                vf = store.vfKey
                adb = store.adbKey
            }
            .confirmationDialog(
                T("替换现有航班并同步更改？", "Replace flights and sync changes?"),
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                titleVisibility: .visible, presenting: pending
            ) { value in
                Button(T("替换", "Replace"), role: .destructive) {
                    do { try store.commit(store.book.replacing(with: value)) } catch {
                        message = error.localizedDescription
                    }
                }
            }
    }
}
