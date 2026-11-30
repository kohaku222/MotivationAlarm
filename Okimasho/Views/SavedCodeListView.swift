//
//  SavedCodeListView.swift
//  Okimasho
//
//  Created by Claude on 2025/12/20.
//

import SwiftUI

struct SavedCodeListView: View {
    @Environment(\.dismiss) var dismiss
    @StateObject private var codeStorage = SavedCodeStorage.shared
    @ObservedObject private var alarmStorage = AlarmStorage.shared

    var onSelect: (String) -> Void  // 選択時にコード値を返す

    @State private var showScanner = false
    @State private var showNameInput = false
    @State private var scannedCode: String = ""
    @State private var scannedCodeType: String = ""
    @State private var newCodeName: String = ""
    @State private var editingCode: SavedCode?
    @State private var showDeleteConfirm = false
    @State private var codeToDelete: SavedCode?
    @State private var undeletableMessage: String?

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                if codeStorage.savedCodes.isEmpty {
                    // 空の状態
                    emptyStateView
                } else {
                    // コード一覧
                    List {
                        ForEach(codeStorage.savedCodes) { savedCode in
                            let usingAlarms = alarmStorage.alarmsUsing(code: savedCode.code)
                            SavedCodeRow(
                                savedCode: savedCode,
                                usedAlarmTimes: usingAlarms.map(\.timeString),
                                onSelect: {
                                    onSelect(savedCode.code)
                                    dismiss()
                                },
                                onEdit: {
                                    editingCode = savedCode
                                    newCodeName = savedCode.name
                                },
                                onDelete: {
                                    if usingAlarms.isEmpty {
                                        codeToDelete = savedCode
                                        showDeleteConfirm = true
                                    } else {
                                        let times = usingAlarms.map(\.timeString).joined(separator: "、")
                                        undeletableMessage = "「\(savedCode.name)」は \(times) のアラームで使用中です。先にそのアラームのコード設定を外してください。"
                                    }
                                }
                            )
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("保存済みコード")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("キャンセル") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showScanner = true }) {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(isPresented: $showScanner) {
                CodeScannerView(
                    isSetup: true,
                    registeredCode: nil,
                    timeLimit: nil
                ) { code, codeType in
                    scannedCode = code
                    scannedCodeType = codeType
                    showScanner = false
                    newCodeName = ""
                    showNameInput = true
                }
            }
            .alert("コードに名前を付ける", isPresented: $showNameInput) {
                TextField("例: 冷蔵庫のバーコード", text: $newCodeName)
                Button("保存") {
                    let name = newCodeName.isEmpty ? "コード \(codeStorage.savedCodes.count + 1)" : newCodeName
                    let savedCode = codeStorage.addCode(name: name, code: scannedCode, codeType: scannedCodeType)
                    // 保存後すぐに選択
                    onSelect(savedCode.code)
                    dismiss()
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("このコードを識別するための名前を入力してください")
            }
            .alert("名前を変更", isPresented: Binding(
                get: { editingCode != nil },
                set: { if !$0 { editingCode = nil } }
            )) {
                TextField("新しい名前", text: $newCodeName)
                Button("保存") {
                    if let code = editingCode {
                        codeStorage.updateCode(id: code.id, newName: newCodeName)
                    }
                    editingCode = nil
                }
                Button("キャンセル", role: .cancel) {
                    editingCode = nil
                }
            }
            .alert("削除の確認", isPresented: $showDeleteConfirm) {
                Button("削除", role: .destructive) {
                    if let code = codeToDelete {
                        codeStorage.deleteCode(id: code.id)
                    }
                    codeToDelete = nil
                }
                Button("キャンセル", role: .cancel) {
                    codeToDelete = nil
                }
            } message: {
                Text("「\(codeToDelete?.name ?? "")」を削除しますか？")
            }
            .alert("削除できません", isPresented: Binding(
                get: { undeletableMessage != nil },
                set: { if !$0 { undeletableMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(undeletableMessage ?? "")
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: "qrcode")
                .font(.system(size: 60))
                .foregroundColor(.gray.opacity(0.5))

            Text("保存されたコードがありません")
                .font(.headline)

            Text("新しいQRコードやバーコードをスキャンして保存しましょう")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)

            Button(action: { showScanner = true }) {
                HStack {
                    Image(systemName: "camera.fill")
                    Text("スキャンして追加")
                }
                .font(.headline)
                .foregroundColor(.white)
                .padding()
                .background(Color.blue)
                .cornerRadius(12)
            }
            .padding(.top, 10)

            Spacer()
        }
    }
}

// MARK: - コード行

struct SavedCodeRow: View {
    let savedCode: SavedCode
    var usedAlarmTimes: [String] = []
    var onSelect: () -> Void
    var onEdit: () -> Void
    var onDelete: () -> Void

    @State private var showActionSheet = false

    var body: some View {
        HStack(spacing: 12) {
            // アイコン
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.blue.opacity(0.1))
                    .frame(width: 44, height: 44)

                Image(systemName: savedCode.codeType.contains("QR") ? "qrcode" : "barcode")
                    .font(.system(size: 20))
                    .foregroundColor(.blue)
            }

            // 情報
            VStack(alignment: .leading, spacing: 4) {
                Text(savedCode.name)
                    .font(.headline)

                HStack(spacing: 8) {
                    Text(savedCode.codeTypeDisplayName)
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.gray.opacity(0.2))
                        .cornerRadius(4)

                    Text(savedCode.createdAtString)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                if !usedAlarmTimes.isEmpty {
                    Label("使用中: \(usedAlarmTimes.joined(separator: "、"))", systemImage: "alarm")
                        .font(.caption)
                        .foregroundColor(.orange)
                }
            }

            Spacer()

            // 操作ボタン
            Button(action: { showActionSheet = true }) {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 22))
                    .foregroundColor(.gray)
            }
            .buttonStyle(.plain)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect()
        }
        .confirmationDialog("操作を選択", isPresented: $showActionSheet, titleVisibility: .visible) {
            Button("このコードを使用", action: onSelect)
            Button("名前を変更", action: onEdit)
            Button("削除", role: .destructive, action: onDelete)
            Button("キャンセル", role: .cancel) {}
        }
    }
}

#Preview {
    SavedCodeListView { code in
        print("Selected: \(code)")
    }
}
