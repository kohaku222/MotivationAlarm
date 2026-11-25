# 引き継ぎメモ（2026-11-25）

## 現状
- 作業場所: `~/アプリ開発/MotivationAlarm`（GitHub `kohaku222/MotivationAlarm`）。`~/アプリ開発/Part2-main` は git のない古いコピーなので使わない。
- アプリ名: Okimasho（起きまsho）。旧名 Part2。Bundle ID は `com.shoike.Okimasho`。
- ブランチ: `feature/alarmkit`。最新コミットは `37f19bb`（未 push・未マージ）。
- 未コミットは Xcode の `xcuserdata/` と `.DS_Store` のみ。コードの書きかけはない。

## feature/alarmkit でやったこと
- ローカル通知（`NotificationManager`）を AlarmKit（`AlarmScheduler`、iOS 26.1 以上）に置き換えた。
- 本アラーム（毎日）と、3分おき×10件の追いかけアラームを予約する。
- QR 付きのアラームは、停止されても60秒後に鳴らし直す。QR で解除すると全部取り消す。
- 2つ目のボタン（QRで解除／アプリを開く）で、アプリの解除画面を開く。
- 前面に戻ったときに予約を同期する。鳴動中なら解除画面を出す。
- 解除後に翌日以降が鳴らない不具合と、複数アラームで別アラームの QR・録音を使ってしまう不具合を修正した。
- `Info.plist` に `NSAlarmKitUsageDescription` を追加した。

## 実機確認の進捗（2026-11-25 時点）
- iPad（第9世代 / iPadOS 26.5.2）に実機インストール済み。Xcode の Accounts に Apple ID を追加して署名した。
  - 無料の Apple ID なので7日で起動できなくなる。そのときは Xcode で ▶︎ を押して入れ直す。
- 起動 → アラーム許可 → アラーム設定までの流れは問題なし（ユーザー確認済み）。
- 実機確認で見つかった「アラームで使用中の保存済みコードを削除できてしまう」は `37f19bb` で修正済み。iPad で再インストールして見た目を確認する。
- 残り: 音を出す必要がある「止まらない頑強性」の確認。音を出せる場所で行う（イヤホンをつないでもアラームは本体スピーカーから鳴るので意味がない）。

## 実機チェックリスト
進め方: Xcode で iPad に ▶︎ → 下の順にテストする。動作ログは Xcode コンソールの `⏰ [AlarmScheduler]` 行に出る。タスクキル後にログを見るには Debug → Attach to Process → Okimasho。

### 済み
- [x] アラーム許可ダイアログが出る
- [x] アラームを設定できる（起動〜設定の流れ）

### 再インストール後に見る
- [ ] 保存済みコード一覧に「使用中: HH:mm」が表示される
- [ ] 使用中のコードを削除しようとすると「削除できません」と表示される

### ラウンド1：QR 付きアラーム（3分後にセット）
- [ ] タスクキル＋消音＋集中モード（おやすみ）でも、ロック画面に全画面表示で鳴る
- [ ] 何も触らずに鳴らしっぱなしにすると何秒で自動停止するか → 結果: ____ 秒（鳴動上限の検討材料）
- [ ] 停止（×）ボタンを押すと約60秒後にまた鳴る
- [ ] 最初の鳴動から3分後・6分後に追いかけアラームが鳴る
- [ ] 「QRで解除」ボタンでアプリが開き、解除画面が出る
- [ ] QR スキャンで止まり、その後の追いかけも鳴らない（10分ほど様子を見る）
- [ ] 解除後にモチベーション音声が再生される
- [ ] 翌日の同じ時刻に再予約される（コンソールに `予約完了: ... 次回=<翌日>`）

### ラウンド2：QR なしアラーム（2分後にセット）
- [ ] 「アプリを開く」ボタンでアプリが開く
- [ ] 停止ボタンを押すと、鳴らし直しなしで解除になる

### ラウンド3：複数アラーム
- [ ] アラームを2〜3個作っても赤いエラー（予約上限 `maximumLimitReached` など）が出ない
- [ ] 複数のアラームを作ったとき、鳴ったアラームの正しい QR・録音が使われる

### 全部 OK になったら
- PR を作って main にマージする（push・PR 作成はユーザーに確認してから）。

## 既知の制限・宿題
- QR で解除しないまま翌日になると、翌日の追いかけアラームが予約されない（アプリを開いて解除すれば再予約される）。実機確認のあとに対応する。
- 将来の構想は `docs/IDEAS.md` にある（起床前ロック、連続起床ボーナス、放置時の鳴動上限）。

## 環境メモ
- ターミナルの developer directory は Command Line Tools を向いているが、`sudo` なしで `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` を付ければ CLI ビルドできる（Xcode 26.6 / iOS SDK 26.5 導入済み）。
  - 例: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project Okimasho.xcodeproj -scheme Okimasho -sdk iphoneos CODE_SIGNING_ALLOWED=NO build`
  - 2026-11-25 時点で `19cd1d8` は BUILD SUCCEEDED（警告は `MotivationPlaybackView.swift` の `UIScreen.main` 非推奨 2件のみ）。
- AlarmKit の API は、ローカル SDK の swiftinterface を一次情報として確認する（iOS 26.1 以降、Alert の stopButton は deprecated）。
