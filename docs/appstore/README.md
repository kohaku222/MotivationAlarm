# App Store 申請の素材と手順

| ファイル | 中身 |
|---|---|
| `metadata.md` | 名前・サブタイトル・説明文・キーワード・カテゴリ・プライバシー表示 |
| `privacy-policy.md` | プライバシーポリシー（Web に公開して URL を使う） |
| `support.md` | サポートページ（Web に公開して URL を使う） |
| `review-notes.md` | 審査メモ（英語の文面と日本語訳） |
| `review-test-qr.png` | 審査用のテスト QR（`OKIMASHO-REVIEW-TEST`）。審査メモに添付する |
| `screenshots/iphone-6.3/` | iPhone 6.3インチ用（1206×2622）6枚（コンセプトを伝える物語仕立て）。App Store Connect の「Dynamic Island搭載iPhone（中型ディスプレイ）」に入れる |
| `screenshots/ipad-13/` | iPad 13インチ用（2064×2752）6枚（iPhone と同じデザイン） |

決めたこと（2026-11-30）: iPhone と iPad の両方に対応、カテゴリはライフスタイル、最初は EU と中国本土を外す、アイコンは今の手描きのまま（アップデートでいつでも変えられる）。

## 申請の手順

1. **公開前に埋める**: `［ ］` の部分（すべて記入済み）
2. **プライバシーポリシーとサポートページを Web に公開**（公開済み: Notion の Web 公開。URL は metadata.md）
3. **App Store Connect でアプリを作る**: マイ App →「＋」→ 新規 App（プラットフォーム iOS、名前、言語は日本語、Bundle ID `com.shoike.Okimasho`、SKU `okimasho-ios`）
4. **掲載情報を入れる**: `metadata.md` の内容、スクショ（iPhone 6.3インチと iPad 13インチ）、プライバシーポリシー URL
5. **App のプライバシー**: 「データを収集しない」
6. **価格と配信状況**: 無料、EU 27か国と中国本土を外す
7. **年齢制限**: 質問にすべて「なし」→ 4+
8. **ビルドをアップロード**: Xcode で実行先を「Any iOS Device」にして Product → Archive → Distribute App → App Store Connect
9. **TestFlight**: 内部テストで自分の iPhone・iPad に入れて最終確認（審査なし）
10. **審査に提出**: バージョンにビルドを選び、`review-notes.md` の英語の文面と `review-test-qr.png` を「App Review に関する情報」に入れて提出

## スクショを撮り直す

UI テスト `AppStoreScreenshots`（`OkimashoUITests/OkimashoUITests.swift`）が、見本データを入れて8画面を撮る。ふだんのテストでは飛ばされる。

```sh
SP=/tmp/okimasho-shots  # 作業用の一時フォルダ
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
# iPhone 17 Pro（6.3インチ。App Store Connect が求めるサイズ）と iPad Pro 13-inch で撮る。端末名は xcrun simctl list devices で確認
# 撮る前にシミュレーターをライトモードにする（ダークモードのまま撮ってしまったことがある）: xcrun simctl ui <端末ID> appearance light
TEST_RUNNER_OKIMASHO_SCREENSHOTS=1 xcodebuild test -project Okimasho.xcodeproj -scheme Okimasho \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -parallel-testing-enabled NO \
  -only-testing:OkimashoUITests/AppStoreScreenshots -resultBundlePath $SP/iphone.xcresult
xcrun xcresulttool export attachments --path $SP/iphone.xcresult --output-path $SP/raw_iphone
```

### 仕上げ（`screenshots/iphone-6.3/` と `screenshots/ipad-13/`）

「やる気のあった昨日の自分が、今朝の自分を起こす」を伝える6枚（昨日の自分が今朝の自分を起こす → 夜に録音 → 布団では止まらない → QR を読むと昨日の自分の声 → 起床前ロック → 3ステップ）。iPhone と iPad で同じデザイン。生のスクショのうち `2_ringing` `3_lock` `7_recorder` `8_playback` を、manifest.json を見て `ringing.png` `lock.png` `recorder.png` `playback.png` に名前を変えてから書き出す。ステータスバーなどの時刻は、物語に合わせて `render.py` が書き換える。文言とレイアウトは `scripts/appstore/story/template.html`（iPad は下のほうの `.ipad` で上書き）。

```sh
uv run --with pillow python scripts/appstore/story/render.py iphone $SP/raw_iphone docs/appstore/screenshots/iphone-6.3
uv run --with pillow python scripts/appstore/story/render.py ipad $SP/raw_ipad docs/appstore/screenshots/ipad-13
```

テスト QR は `scripts/appstore/make_review_qr.py` で作り直せる。
