//
//  SettingsView.swift
//  Okimasho
//
//  アプリ全体の設定（起床前ロック・猶予時間）と、下のタブの「設定」画面。
//

import SwiftUI

// MARK: - 設定値

enum AppSettings {
    static let lockLeadMinutesKey = "lockLeadMinutes"
    static let graceSecondsKey = "graceSeconds"

    static let defaultLockLeadMinutes = 60

    /// 公開しているプライバシーポリシーとサポートページ（docs/appstore/ の内容を Notion で Web 公開したもの）
    static let privacyPolicyURL = URL(string: "https://towering-trillium-a8b.notion.site/sho-42884dd756c7812eb80ccbb7cc8c1965")!
    static let supportURL = URL(string: "https://towering-trillium-a8b.notion.site/sho-42884dd756c781c99298d1a9b7da52a1")!
    static let defaultGraceSeconds = 60

    /// 起床前ロックの選択肢（分。0 はオフ）
    static let lockLeadOptions = [0, 30, 60, 90, 120, 180]
    /// 猶予時間の選択肢（秒）
    static let graceOptions = [30, 60, 90, 120]

    /// 鳴る時刻の何分前から起床前ロックをかけるか（0 はオフ）
    static var lockLeadMinutes: Int {
        UserDefaults.standard.object(forKey: lockLeadMinutesKey) as? Int ?? defaultLockLeadMinutes
    }

    /// 猶予時間（秒）。QR で解除せずに止めてから鳴り直すまで、および QR 読み取り中に音を止めておく時間
    static var graceSeconds: Int {
        UserDefaults.standard.object(forKey: graceSecondsKey) as? Int ?? defaultGraceSeconds
    }

    static var lockLeadTime: TimeInterval { TimeInterval(lockLeadMinutes * 60) }

    /// 「オフ」「30分前」「1時間30分前」
    static func lockLeadLabel(_ minutes: Int) -> String {
        guard minutes > 0 else { return "オフ" }
        let hours = minutes / 60
        let rest = minutes % 60
        switch (hours, rest) {
        case (0, _): return "\(rest)分前"
        case (_, 0): return "\(hours)時間前"
        default: return "\(hours)時間\(rest)分前"
        }
    }

    /// 「30秒」「1分」「1分30秒」
    static func graceLabel(_ seconds: Int) -> String {
        let minutes = seconds / 60
        let rest = seconds % 60
        switch (minutes, rest) {
        case (0, _): return "\(rest)秒"
        case (_, 0): return "\(minutes)分"
        default: return "\(minutes)分\(rest)秒"
        }
    }
}

// MARK: - 設定画面

struct SettingsView: View {
    @State private var showSetupGuide = false
    @ObservedObject private var alarmStorage = AlarmStorage.shared
    @AppStorage(AppSettings.lockLeadMinutesKey) private var lockLeadMinutes = AppSettings.defaultLockLeadMinutes
    @AppStorage(AppSettings.graceSecondsKey) private var graceSeconds = AppSettings.defaultGraceSeconds
    @AppStorage(ReminderNotifications.enabledKey) private var reminderEnabled = false
    @AppStorage(ReminderNotifications.bedtimeKey) private var bedtimeMinutes = ReminderNotifications.defaultBedtimeMinutes
    @ObservedObject private var reminders = ReminderNotifications.shared

    /// オンにするときは通知の許可を求め、許可されなければオフのまま
    private func setReminderEnabled(_ isOn: Bool) {
        Task {
            reminderEnabled = isOn ? await reminders.requestAuthorization() : false
            await reminders.refresh()
        }
    }

    /// 寝る時刻（0時からの分）を時刻の選択に合わせる
    private var bedtimeBinding: Binding<Date> {
        Binding(
            get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(bedtimeMinutes * 60)) },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                bedtimeMinutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                Task { await reminders.refresh() }
            }
        )
    }

    /// 起床前ロック中のアラームがあるか。あれば設定を変えられない（ロックを外す抜け道になるため）
    private func isLocked(at now: Date = Date()) -> Bool {
        alarmStorage.isRinging || alarmStorage.alarms.contains {
            $0.isLocked(at: now, leadTime: TimeInterval(lockLeadMinutes * 60))
        }
    }

    /// 変更する瞬間にもロックを確かめる（画面を開いたあとでロックがかかった場合）
    private func guarded(_ value: Binding<Int>) -> Binding<Int> {
        Binding(
            get: { value.wrappedValue },
            set: { newValue in
                if isLocked() {
                    print("🔒 起床前ロック中のため設定を変更しません")
                } else {
                    value.wrappedValue = newValue
                }
            }
        )
    }

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { context in
            let isLocked = isLocked(at: context.date)
            Form {
                if isLocked {
                    Section {
                        Label("起床前ロック中は設定を変更できません", systemImage: "lock.fill")
                            .foregroundColor(.orange)
                    }
                }

                Section {
                    Picker("ロックを始める時間", selection: guarded($lockLeadMinutes)) {
                        ForEach(AppSettings.lockLeadOptions, id: \.self) { minutes in
                            Text(AppSettings.lockLeadLabel(minutes)).tag(minutes)
                        }
                    }
                } header: {
                    Label("起床前ロック", systemImage: "lock.fill")
                } footer: {
                    Text("QRコード・バーコードを登録したアラームは、鳴る時刻のこの時間前から、オフ・削除・時刻やコードの変更に、コードのスキャンか緊急脱出が必要になります。早く目が覚めて、鳴る前に切って二度寝するのを防ぎます。")
                }
                .disabled(isLocked)

                Section {
                    Picker("猶予時間", selection: guarded($graceSeconds)) {
                        ForEach(AppSettings.graceOptions, id: \.self) { seconds in
                            Text(AppSettings.graceLabel(seconds)).tag(seconds)
                        }
                    }
                } header: {
                    Label("止めてから鳴り直すまで", systemImage: "arrow.clockwise")
                } footer: {
                    Text("コードで解除せずにアラームを止めたとき、もう一度鳴るまでの時間です。コードを読み取っている間に音を止めておく時間も同じです。長くするほど、コードを遠くに置けます。")
                }
                .disabled(isLocked)

                // 起床前ロックとは関係ない（抜け道にならない）ので、ロック中も変えられる
                Section {
                    Toggle("寝る前に知らせる", isOn: Binding(
                        get: { reminderEnabled },
                        set: { setReminderEnabled($0) }
                    ))
                    if reminderEnabled {
                        DatePicker("寝る時刻", selection: bedtimeBinding, displayedComponents: .hourAndMinute)
                    }
                    if reminders.isDenied {
                        Button("通知を許可する（設定アプリ）") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                } header: {
                    Label("寝る前の録音リマインド", systemImage: "moon.fill")
                } footer: {
                    Text("寝る時刻の30分前に、明日の朝の自分へ声を残すようお知らせします。届くのは、明日のコード付きアラームの声をもう聞いたことがある夜と、明日のアラームが入っていない夜です。")
                }

                Section {
                    NavigationLink {
                        WakeRecordListView()
                    } label: {
                        Label("起床の記録", systemImage: "list.bullet.clipboard")
                    }
                }

                Section {
                    Button {
                        showSetupGuide = true
                    } label: {
                        Label("はじめての案内をもう一度見る", systemImage: "questionmark.circle")
                    }
                } header: {
                    Text("使い方")
                }

                Section {
                    Link(destination: AppSettings.supportURL) {
                        Label("サポート・お問い合わせ", systemImage: "envelope")
                    }
                    Link(destination: AppSettings.privacyPolicyURL) {
                        Label("プライバシーポリシー", systemImage: "hand.raised")
                    }
                    LabeledContent("バージョン", value: appVersion)
                } header: {
                    Text("このアプリについて")
                }
            }
            // iPad で横に広がりすぎないよう、読みやすい幅で中央に置く
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            }
            .navigationTitle("設定")
        }
        .fullScreenCover(isPresented: $showSetupGuide) {
            SetupGuideView {
                showSetupGuide = false
            }
        }
    }

    /// 「1.0 (1)」
    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "-"
        let build = info?["CFBundleVersion"] as? String ?? "-"
        return "\(version) (\(build))"
    }
}

#Preview {
    SettingsView()
}
