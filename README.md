# ARペイント（iPhone）

ARKit + SceneKit + SwiftUI で作った、空間に3Dの線を描くアプリです。

## 機能
- 画面をなぞると、指の先（10〜150cm先）の空間に立体の線が描けます。指を止めたままiPhoneを動かしても描けます。
- ブラシ：ブラシ／メタリック／毛筆／カリグラフィ ブラシ／エアブラシ／マーカー／鉛筆／クレヨン（平ら）／水彩ブラシ／ネオン／リボン／ドット／ブロック（シンプル・ランダム・メタリック）
- 消しゴム：なぞった部分だけ消せます（線の途中だけ消すことも可能）
- 9色のパレットと自由色（不透明度も設定可）、太さ・奥行きの調整
- 描き方：フリー／直線（始点と終点をタップ）／曲線（2点をタップして曲がりを調整→確定）
- 調整モード（手のアイコン）：線をタップして〇をドラッグ。直線・曲線は伸ばす・向きを変える・曲げる、フリーハンドは角度そのままで伸び縮み。線ごとドラッグで移動、2本指でつまんで拡大・縮小、操作アイコン（横回転・縦回転・立体回転・コピー・ペースト・削除）、2本指でひねって画面上で回転
- 奥行の補助線（表示／非表示を切り替え）
- 一時保存と再開（部屋を認識して元の場所に戻す／見つからなければ目の前に置く）
- まとめて選択（四角で囲んで選択・タップで追加/除外）とグループ化／解除。グループは全体の中心でまとめて移動・回転・拡大縮小・コピー・削除
- 1つ戻る・1つ進む（消しゴムも元に戻せる）、全消去、位置のリセット、写真への保存
- 録画：ARの映像（カメラ＋描いた線）だけを動画で写真アプリに保存（ボタンやパネルは映らない）

## 動作環境
- iOS 16以降、ARKit対応のiPhone（iPhone 6s／SE 第1世代以降）
- Xcode 15以降を入れたMac

## Windowsしかない場合（Mac不要）
GitHubのMacでビルドしてもらい、Windowsの **Sideloadly** でiPhoneに入れます。
1. GitHubで新しいリポジトリを作り、このフォルダの中身（`.github` フォルダも含む）をアップロード
2. リポジトリの **Actions** タブ → 「Build IPA (unsigned)」が自動で動く（数分）。止まっていれば「Run workflow」
3. 完了したら、その実行ページ下部の **Artifacts** から `ARPaint-ipa` をダウンロードして解凍 → `ARPaint.ipa`
4. Windowsに **iTunes（Apple公式サイト版）** と **Sideloadly** を入れる
5. iPhoneをUSBでつなぎ、Sideloadlyに `ARPaint.ipa` をドラッグ → Apple IDを入れて Start
6. iPhoneで「設定 → 一般 → VPNとデバイス管理」で自分のApple IDを信頼、「設定 → プライバシーとセキュリティ → デベロッパモード」をオン

※ 無料のApple IDだと **7日で起動できなくなる**ので、そのときはSideloadlyでもう一度入れ直します（データは消えません）。
※ ビルドが失敗した場合は、Actionsのログに出たエラーをそのまま貼ってください。

## ビルド方法（Macがある場合）

### A. XcodeGenを使う（簡単）
```sh
brew install xcodegen
cd ARPaint
xcodegen
open ARPaint.xcodeproj
```

### B. 手動で作る
1. Xcode → New Project → iOS → **App**（Interface: SwiftUI, Language: Swift）、名前は `ARPaint`
2. 自動で作られた `ContentView.swift` と `ARPaintApp.swift` を削除し、`ARPaint/` フォルダ内の4つの `.swift` ファイルをドラッグして追加
3. Target → **Info** タブに次のキーを追加
   - `Privacy - Camera Usage Description`：空間に絵を描くためにカメラを使用します
   - `Privacy - Photo Library Additions Usage Description`：描いた絵を写真に保存します

### iPhoneで動かす
1. iPhoneをMacにつなぎ、Xcode上部で実機を選ぶ
2. Target → **Signing & Capabilities** → Team に自分のApple IDを設定（無料アカウントでも可。Bundle IDがほかと重なったら変更）
3. ▶︎ で実行。初回はiPhoneの「設定 → 一般 → VPNとデバイス管理」で開発元を信頼し、「開発者モード」をオンにする

※ シミュレーターではカメラが使えないため、実機が必要です。

## ファイル構成
| ファイル | 内容 |
|---|---|
| `ARPaintApp.swift` | アプリの入り口 |
| `ContentView.swift` | UI（パレット、スライダー、ボタン） |
| `Brush.swift` | ブラシの種類と一覧用の見本 |
| `PaintController.swift` | ARセッション、タッチ処理、消しゴム、取り消し |
| `StrokeGeometry.swift` | ブラシごとの3Dメッシュの生成 |
