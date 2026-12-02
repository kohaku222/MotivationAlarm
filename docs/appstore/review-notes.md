# 審査メモ（App Store Connect の「App Review に関する情報」）

- サインイン: **不要**（「サインインが必要」のチェックを外す）
- 連絡先: 氏名・電話番号・メールは App Store Connect の入力欄に直接入れる（ここには書かない）
- 添付ファイル: `review-test-qr.png`（審査用のテスト QR）を添付する

## メモ欄に貼る文面（英語）

```
Thank you for reviewing KoeOki.

KoeOki is an alarm clock that keeps ringing until the user scans a QR code or barcode they registered in advance (e.g. a code placed in the bathroom), so they have to get out of bed to stop it. Alarms are scheduled with AlarmKit. No account or sign-in is required, and no data leaves the device.

HOW TO TEST
1. On first launch, allow "Alarms & Timers".
2. Tap "+" to create an alarm 2 minutes from now and tap 保存 (Save).
3. On the alarm card, tap "QR・バーコード", then scan the attached test QR code (review-test-qr.png, content: OKIMASHO-REVIEW-TEST) shown on another screen or printed, give it any name, and save.
4. Wait for the alarm. It rings even if the app is closed or the device is in Silent / Focus mode.
   - Tapping the system Stop button does not end it: it rings again after the grace period (60 s by default).
   - Tap "スキャンして解除" (Scan to dismiss) to open the app, then scan the test QR code to dismiss.
5. If no code is at hand, "コードが手元にない（緊急脱出）" (Emergency escape) lets the user dismiss the alarm by typing the 60 random characters shown on screen. It stays quiet while typing, and rings again if typing stops for 15 seconds.
6. Pre-wake lock: for alarms with a registered code, turning off, deleting or editing the alarm within 1 hour before it rings requires scanning the code or the emergency escape. This prevents users from switching the alarm off after waking up early and then falling back asleep. It can be changed or turned off in the 設定 (Settings) tab.
7. Alarms without a registered code behave like a normal alarm and stop with one tap.

BACKGROUND AUDIO
The "audio" background mode is used only to keep the alarm sound (and the user's own recorded message) playing on the dismiss screen if the user goes to the Home Screen or locks the device while the alarm is ringing. The app does not play silent audio to stay alive. Scheduled alarms themselves are delivered by AlarmKit.

NOTIFICATIONS (new in 1.1)
All notifications are local notifications created on the device; no server is used.
- Bedtime reminder (optional, Settings > 寝る前の録音リマインド): 30 minutes before the bedtime the user sets, a reminder to record tomorrow morning's voice message. To try it, set the bedtime to about 31 minutes from now.
- Wake-up check: 2 hours after an alarm is dismissed by scanning the code (or the emergency escape), a notification asks whether the user got up; it can be answered with the notification buttons.

PERMISSIONS
- Camera: scanning the QR code / barcode used to stop the alarm. Images are not stored or sent.
- Microphone: recording an optional motivational message that is played after the alarm is dismissed. Recordings stay on the device.
- Notifications: the optional bedtime reminder and the wake-up check above.
```

## メモの日本語訳（自分で確認する用）

- サインイン不要。データは端末の外に出ない
- 手順: 許可 → 2分後のアラームを作る → カードの「QR・バーコード」から添付のテスト QR を登録 → 鳴るのを待つ（閉じていても・消音でも鳴る）→ システムの停止では終わらず猶予時間後にまた鳴る →「スキャンして解除」でアプリを開き QR を読むと止まる
- 緊急脱出: 60文字を入力すると止まる。入力中は静かで、15秒手が止まると鳴る
- 起床前ロック: コード付きのアラームは鳴る1時間前からオフ・削除・編集にスキャンか緊急脱出が必要。設定で変更・オフにできる
- 背景 Audio: 鳴っている解除画面の音を、ホームに戻ったりロックしても鳴らし続けるためだけに使う。無音を流して生き延びることはしない
- カメラ・マイク・通知の用途
- 1.1 から: 通知はすべて端末の中で作るローカル通知。寝る前の録音リマインド（寝る時刻の30分前。試すときは寝る時刻を今から約31分後に）と、解除の2時間後の「起きられた？」
