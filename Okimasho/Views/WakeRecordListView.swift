//
//  WakeRecordListView.swift
//  Okimasho
//
//  起床の記録の一覧（設定タブから開く）。新しい順に並べ、タップで答えを直せる。
//  分析の形はまだ決めていないので、今は一覧と修正だけ。
//

import SwiftUI

struct WakeRecordListView: View {
    @ObservedObject private var storage = WakeRecordStorage.shared

    var body: some View {
        List {
            if storage.records.isEmpty {
                Text("まだ記録はありません。コードか緊急脱出でアラームを止めると、2時間後に「起きられた？」をお聞きします。")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            ForEach(storage.records) { record in
                Menu {
                    ForEach(WakeRecord.Result.answers, id: \.self) { result in
                        Button {
                            storage.setResult(result, for: record.id)
                            ReminderNotifications.shared.clearWakeCheck(for: record.id)
                        } label: {
                            if record.result == result {
                                Label(result.label, systemImage: "checkmark")
                            } else {
                                Text(result.label)
                            }
                        }
                    }
                } label: {
                    row(record)
                }
            }
        }
        .navigationTitle("起床の記録")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ record: WakeRecord) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.dismissedAt.formatted(.dateTime.month().day().weekday()))
                    .foregroundColor(.primary)
                Text([record.alarmTime, record.alarmLabel].compactMap { $0 }.joined(separator: " "))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Text(record.result.label)
                .foregroundColor(color(for: record.result))
        }
    }

    private func color(for result: WakeRecord.Result) -> Color {
        switch result {
        case .awake: return .blue
        case .overslept: return .orange
        case .skipped, .unanswered: return .secondary
        }
    }
}

#Preview {
    NavigationStack { WakeRecordListView() }
}
