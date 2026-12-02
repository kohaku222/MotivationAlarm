//
//  SetupGuideView.swift
//  Okimasho
//
//  Created by Claude on 2025/01/04.
//

import SwiftUI

struct SetupGuideView: View {
    @Environment(\.dismiss) var dismiss
    var onComplete: () -> Void

    @State private var currentStep = 0
    @ObservedObject private var scheduler = AlarmScheduler.shared
    @ObservedObject private var reminders = ReminderNotifications.shared
    @AppStorage(ReminderNotifications.enabledKey) private var reminderEnabled = false
    @State private var bedtime = Calendar.current.startOfDay(for: Date())
        .addingTimeInterval(TimeInterval(ReminderNotifications.bedtimeMinutes * 60))

    /// 最後のステップの番号
    private let lastStep = 3

    var body: some View {
        VStack(spacing: 0) {
            // ヘッダー
            HStack {
                Spacer()
                Button("スキップ") {
                    completeSetup()
                }
                .foregroundColor(.secondary)
            }
            .padding()

            // コンテンツ
            TabView(selection: $currentStep) {
                // ステップ1: ようこそ
                welcomeStep
                    .tag(0)

                // ステップ2: アラームの許可
                permissionStep
                    .tag(1)

                // ステップ3: 寝る時刻（寝る前の録音リマインド）
                bedtimeStep
                    .tag(2)

                // ステップ4: 完了
                completeStep
                    .tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            // 次へボタン
            Button(action: nextStep) {
                Text(currentStep == lastStep ? "はじめる" : "次へ")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.blue)
                    .cornerRadius(12)
            }
            .padding(.horizontal, 40)
            .padding(.bottom, 40)
        }
        .background(Color(.systemBackground))
    }

    // MARK: - ステップ1: ようこそ

    private var welcomeStep: some View {
        VStack(spacing: 30) {
            Spacer()

            Image(systemName: "alarm.fill")
                .font(.system(size: 80))
                .foregroundColor(.blue)

            Text("起きまshoへようこそ！")
                .font(.largeTitle)
                .fontWeight(.bold)

            Text("確実に起きるためのアラームアプリです。\nQRコードかバーコードをスキャンしないと止められません！")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)

            Spacer()
            Spacer()
        }
    }

    // MARK: - ステップ2: アラームの許可

    private var permissionStep: some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: "alarm.waves.left.and.right.fill")
                .font(.system(size: 60))
                .foregroundColor(.orange)

            Text("アラームの許可")
                .font(.title)
                .fontWeight(.bold)

            Text("アプリを閉じていても、おやすみモードや\nマナーモードでも確実に鳴らすために\nアラームの使用を許可してください")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            if scheduler.isAuthorized {
                Label("許可されています", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundColor(.green)
            } else if scheduler.authorizationState == .denied {
                // 拒否済みの場合は設定アプリから変更してもらう
                Button(action: openSettings) {
                    HStack {
                        Image(systemName: "gear")
                        Text("設定で許可する")
                    }
                    .font(.headline)
                    .foregroundColor(.blue)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color.blue.opacity(0.1))
                    .cornerRadius(12)
                }
                .padding(.horizontal, 40)
            } else {
                Button(action: {
                    Task { await scheduler.requestAuthorization() }
                }) {
                    HStack {
                        Image(systemName: "alarm")
                        Text("アラームを許可する")
                    }
                    .font(.headline)
                    .foregroundColor(.blue)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color.blue.opacity(0.1))
                    .cornerRadius(12)
                }
                .padding(.horizontal, 40)
            }

            Spacer()
        }
    }

    // MARK: - ステップ3: 寝る時刻

    private var bedtimeStep: some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: "moon.stars.fill")
                .font(.system(size: 60))
                .foregroundColor(.indigo)

            Text("いつも寝る時刻は？")
                .font(.title)
                .fontWeight(.bold)

            Text("寝る30分前に、明日の朝の自分へ\n声を残すようお知らせします。\n毎晩新しい声のほうが、目が覚めます")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            DatePicker("寝る時刻", selection: $bedtime, displayedComponents: .hourAndMinute)
                .labelsHidden()
                .datePickerStyle(.wheel)
                .frame(maxHeight: 150)
                .clipped()

            if reminderEnabled {
                Label("お知らせします", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundColor(.green)
            } else {
                Button(action: enableReminder) {
                    HStack {
                        Image(systemName: "bell")
                        Text("寝る前に知らせてもらう")
                    }
                    .font(.headline)
                    .foregroundColor(.blue)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color.blue.opacity(0.1))
                    .cornerRadius(12)
                }
                .padding(.horizontal, 40)
            }

            Text("あとから設定タブで変えられます")
                .font(.caption)
                .foregroundColor(.secondary)

            Spacer()
        }
        .onChange(of: bedtime) { _, date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            UserDefaults.standard.set((parts.hour ?? 0) * 60 + (parts.minute ?? 0), forKey: ReminderNotifications.bedtimeKey)
            Task { await reminders.refresh() }
        }
    }

    // MARK: - ステップ4: 完了

    private var completeStep: some View {
        VStack(spacing: 30) {
            Spacer()

            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 80))
                .foregroundColor(.green)

            Text("準備完了！")
                .font(.largeTitle)
                .fontWeight(.bold)

            VStack(spacing: 12) {
                FeatureRow(icon: "mic.fill", color: .blue, text: "自分の声でモチベーションUP")
                FeatureRow(icon: "qrcode", color: .orange, text: "QR・バーコードのスキャンで確実に起床")
                FeatureRow(icon: "bell.badge.fill", color: .red, text: "止めてもまた鳴る、二度寝防止")
            }
            .padding(.horizontal, 40)

            Spacer()
            Spacer()
        }
    }

    // MARK: - Actions

    private func nextStep() {
        if currentStep < lastStep {
            withAnimation {
                currentStep += 1
            }
        } else {
            completeSetup()
        }
    }

    private func enableReminder() {
        Task {
            reminderEnabled = await reminders.requestAuthorization()
            await reminders.refresh()
        }
    }

    private func completeSetup() {
        UserDefaults.standard.set(true, forKey: "hasCompletedSetup")
        onComplete()
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

// MARK: - 機能紹介の行

struct FeatureRow: View {
    let icon: String
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundColor(color)
                .frame(width: 30)

            Text(text)
                .font(.body)

            Spacer()
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(10)
    }
}

#Preview {
    SetupGuideView {
        print("Setup completed")
    }
}
