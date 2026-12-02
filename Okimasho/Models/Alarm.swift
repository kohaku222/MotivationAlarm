//
//  Alarm.swift
//  Okimasho
//
//  Created by Claude on 2025/12/20.
//

import Foundation

struct Alarm: Identifiable, Codable {
    var id: UUID = UUID()
    var time: Date
    var isEnabled: Bool = true
    var voiceRecordingURL: URL?
    var qrCode: String?
    var label: String?
    /// 鳴らす曜日（Calendar の weekday: 1=日 〜 7=土）。空なら次の1回だけ鳴らす
    var weekdays: Set<Int> = Alarm.everyDay
    /// 鳴らす音
    var sound: AlarmSound = .standard

    static let everyDay: Set<Int> = Set(1...7)
    static let weekdaysOnly: Set<Int> = Set(2...6)
    static let weekend: Set<Int> = [1, 7]
    /// 画面に並べる順（月曜始まり）
    static let displayOrder = [2, 3, 4, 5, 6, 7, 1]
    /// 曜日の短い名前（index は weekday - 1）
    static let weekdaySymbols = ["日", "月", "火", "水", "木", "金", "土"]

    // 時刻を "HH:mm" 形式の文字列で取得
    var timeString: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: time)
    }

    // 時と分を個別に取得
    var hour: Int {
        Calendar.current.component(.hour, from: time)
    }

    var minute: Int {
        Calendar.current.component(.minute, from: time)
    }

    // 音声録音が設定されているか
    var hasVoiceRecording: Bool {
        voiceRecordingURL != nil
    }

    // QRコードが設定されているか
    var hasQRCode: Bool {
        qrCode != nil && !qrCode!.isEmpty
    }

    /// くり返さない（次の1回だけ鳴る）アラームか
    var isOneShot: Bool {
        weekdays.isEmpty
    }

    /// 「毎日」「平日」「月・水・金」などの表示
    var repeatDescription: String {
        switch weekdays {
        case Self.everyDay: return "毎日"
        case Self.weekdaysOnly: return "平日"
        case Self.weekend: return "週末"
        case []: return "1回だけ"
        default:
            return Self.displayOrder
                .filter { weekdays.contains($0) }
                .map { Self.weekdaySymbols[$0 - 1] }
                .joined(separator: "・")
        }
    }

    /// date より後で、次に鳴る日時
    func nextFireDate(after date: Date, calendar: Calendar = .current) -> Date? {
        let time = calendar.dateComponents([.hour, .minute], from: self.time)
        let days: [Int?] = isOneShot ? [nil] : weekdays.map { $0 }
        return days.compactMap { weekday in
            calendar.nextDate(
                after: date,
                matching: DateComponents(hour: time.hour, minute: time.minute, second: 0, weekday: weekday),
                matchingPolicy: .nextTime
            )
        }.min()
    }

    /// 起床前ロック中か（QR 付きでオン、次に鳴るまで leadTime 以内）。
    /// ロック中は、オフ・削除・時刻やQRの変更に QR か緊急脱出が必要になる。
    /// QR なしのアラームは鳴っても1タップで止まる普通のアラームなので、ロックしない。
    func isLocked(at now: Date, leadTime: TimeInterval, calendar: Calendar = .current) -> Bool {
        guard isEnabled, hasQRCode, leadTime > 0, let next = nextFireDate(after: now, calendar: calendar) else {
            return false
        }
        return next.timeIntervalSince(now) <= leadTime
    }

    // MARK: - 表示用

    /// 「あと6時間12分」
    static func countdownText(from now: Date, to date: Date) -> String {
        let minutes = Int(date.timeIntervalSince(now) / 60)
        if minutes < 1 { return "まもなく" }
        let hours = minutes / 60
        let rest = minutes % 60
        return hours > 0 ? "あと\(hours)時間\(rest)分" : "あと\(rest)分"
    }

    /// 「今日」「明日」「木曜」
    static func dayLabel(for date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "今日" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow) {
            return "明日"
        }
        return weekdaySymbols[calendar.component(.weekday, from: date) - 1] + "曜"
    }
}

// MARK: - 保存形式

extension Alarm {
    private enum CodingKeys: String, CodingKey {
        case id, time, isEnabled, voiceRecordingURL, qrCode, label, weekdays, sound
    }

    /// 曜日を追加する前に保存されたアラームは「毎日」として読む
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        time = try container.decode(Date.self, forKey: .time)
        isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        // 録音は Documents に置いている。アプリの更新・入れ直しで保存場所のパスが変わるので、
        // 保存されていたフルパスではなく、ファイル名から今の Documents の場所を組み立て直す
        voiceRecordingURL = try container.decodeIfPresent(URL.self, forKey: .voiceRecordingURL).map {
            FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent($0.lastPathComponent)
        }
        qrCode = try container.decodeIfPresent(String.self, forKey: .qrCode)
        label = try container.decodeIfPresent(String.self, forKey: .label)
        // 範囲外の値は捨てる（壊れたデータで曜日の変換が落ちないように）
        weekdays = (try container.decodeIfPresent(Set<Int>.self, forKey: .weekdays) ?? Self.everyDay)
            .filter { (1...7).contains($0) }
        // 音を選べるようにする前のアラームや、知らない音は「いつもの音」
        sound = (try? container.decodeIfPresent(AlarmSound.self, forKey: .sound)) ?? .standard
    }
}

// MARK: - アラーム音

/// アプリに入っている音（scripts/sounds/make_alarm_sounds.py で合成。いつもの音は自作）。
/// AlarmKit で確実に鳴らすため、どれもアプリ本体に入れ、30秒未満にしてある
enum AlarmSound: String, Codable, CaseIterable, Identifiable {
    case standard = "alarm"
    case morning = "alarm_morning"
    case turkish = "alarm_turkish"
    case chime = "alarm_chime"
    case bell = "alarm_bell"

    var id: String { rawValue }

    /// AlarmKit に渡すファイル名
    var fileName: String { rawValue + ".caf" }

    var url: URL? { Bundle.main.url(forResource: rawValue, withExtension: "caf") }

    var label: String {
        switch self {
        case .standard: return "いつもの音"
        case .morning: return "朝（グリーグ）"
        case .turkish: return "トルコ行進曲（モーツァルト）"
        case .chime: return "やさしいチャイム"
        case .bell: return "目覚まし時計のベル"
        }
    }

    var detail: String? {
        switch self {
        case .chime: return "だんだん大きくなります"
        case .bell: return "強めの音で、しっかり起こします"
        default: return nil
        }
    }
}
