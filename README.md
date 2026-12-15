# 社長の数字（TACHYON Field 社長用ダッシュボード iPhone アプリ）

TACHYON Field の「社長用ダッシュボード」を iPhone で見るためのアプリです。

- 管理者が Field の画面で数字のカードを選んで並べ、見る人（社長など）に共有します。
- 見る人はこのアプリでサインインし、会社を選ぶと、共有されたダッシュボードが開きます。
- 数字は見る人自身の権限で読みます。見る権限がない数字は「この数字を見る権限がありません。」と出ます。

Web 版（`/exec`）と同じカード・同じ読み方です。

## できること

- サインイン（Cognito のマネージドログイン。ASWebAuthenticationSession + PKCE）。トークンは Keychain に入れます
- 会社（テナント）を選ぶ・切り替える
- 共有されたダッシュボードをタブで切り替える
- カード：売上・粗利（粗利率つき）・今日の口座残高・店舗別の売上（棒つき一覧、8 店まで）・売掛／買掛の残り・未入金の請求・注文数・新規顧客数・今日の予約
- 引っぱって更新。画面の上に「HH:MM 時点」と、いつ読んだ数字かを出します
- アプリに戻ったとき、5 分以上たっていたら読み直します

## 必要なもの

- Xcode 26 以上（iOS 17 以上で動きます）
- 設定の値（下の「設定の作り方」）。値は社内で受け取ってください。このリポジトリには入っていません

## 設定の作り方

サインインの行き先や API の場所は、`Config/Config.xcconfig` に書きます。このファイルは `.gitignore` に入っていて、git には入りません。

1. 見本を写します。

   ```bash
   cp Config/Config.example.xcconfig Config/Config.xcconfig
   ```

2. `Config/Config.xcconfig` に値を入れます。xcconfig では `//` から後ろがコメントになるので、URL は `https://` を付けずにホスト名だけを書きます。

   | 名前 | 中身 |
   | --- | --- |
   | `APP_BUNDLE_ID` | アプリの ID |
   | `APP_DEVELOPMENT_TEAM` | 実機で動かすときの Apple Developer のチーム ID（シミュレーターだけなら空でよい） |
   | `COGNITO_DOMAIN` | Cognito のマネージドログインのドメイン（ホスト名） |
   | `COGNITO_CLIENT_ID` | Cognito のアプリクライアント ID（シークレットのない公開クライアント） |
   | `COGNITO_REDIRECT_SCHEME` | サインイン後に戻る URL のスキーム。`<スキーム>://auth/callback` をアプリクライアントのコールバック URL に登録しておく |
   | `FIELD_API_SCHEME` | ふつうは `https`。手元の API を使うときだけ `http` |
   | `FIELD_API_HOST` | TACHYON Field の API のホスト名 |
   | `FIELD_LIST_OPERATOR_ID` / `FIELD_PLATFORM_ID` | 会社の一覧を読むときに付けるテナント ID |

設定が足りないままビルドすると、アプリは「設定が足りません」と足りない名前を出します。そこから「見本の数字で試す」で、架空の会社（テスト商事株式会社）の数字を見られます。

## ビルドと実行

Xcode で `FieldExec.xcodeproj` を開き、`FieldExec` スキームで実行します。コマンドでは次のとおりです。

```bash
xcodebuild -project FieldExec.xcodeproj -scheme FieldExec \
  -destination 'platform=iOS Simulator,name=iPhone 17' build
```

### 見本の数字で動かす

サインインなしで画面を確かめるときは、起動引数に `-FieldExecDemo YES` を付けます（Xcode のスキームの Arguments、または `xcrun simctl launch <端末> <アプリの ID> -FieldExecDemo YES`）。Debug ビルドではサインイン画面の「見本の数字で試す」からも開けます。見本の会社名・店名・数字はすべて架空です。

## テスト

```bash
xcodebuild -project FieldExec.xcodeproj -scheme FieldExec \
  -destination 'platform=iOS Simulator,name=iPhone 17' test
```

- `DecodingTests`：API の応答（ダッシュボード・会社の一覧・トークン）の読み方、PKCE、サインインの URL
- `CardLoaderTests`：カードの組み立て（読む API と日付、まとめ読み、見る権限がないとき、読めなかったとき）と数字の見せ方
- `SnapshotTests`：見本の数字で画面を画像に描きます。`TEST_RUNNER_SNAPSHOT_DIR=<フォルダ>` を付けて実行すると、そこに PNG が出ます

## つくり

| 場所 | 中身 |
| --- | --- |
| `FieldExec/App` | 設定の読み込み（`AppConfig`）、アプリの状態（`AppModel`）、ダッシュボードの状態（`DashboardModel`） |
| `FieldExec/Auth` | サインイン（`WebSignIn`）、トークンの更新（`SessionStore`）、Keychain |
| `FieldExec/API` | API への出入り口（`FieldHTTP`）と応答の形 |
| `FieldExec/Cards` | カードの定義・数字の読み方（`ExecutiveCardLoader`）・見せ方 |
| `FieldExec/Views` | 画面 |
| `FieldExec/Demo` | 見本の API |

読む API（どれも見る人のトークンと、選んだ会社のヘッダー `x-operator-id` / `x-platform-id` を付けます）：

- `GET /v1/field/me/executive-dashboards`：自分に共有されたダッシュボード
- `GET /v1/erp/sales-dashboard`：売上・未入金の請求
- `GET /v1/erp/profit-summary`：粗利・粗利率
- `GET /v1/erp/reconciliation/daily-balances`：今日の口座残高
- `GET /v1/erp/master-control/organization/reports/daily-flash`：店舗別の売上（月初から昨日まで）
- `GET /v1/erp/ar-ap/summary`：売掛・買掛
- `GET /v1/storekit/orders`：注文数・新規顧客数
- `GET /v1/erp/reservations`：今日の予約
- `POST /get_tenants`：入れる会社の一覧

## 秘密の情報について

鍵・社内の URL・テナント ID・メールアドレス・実在の会社名は、このリポジトリに入れません。値は `Config/Config.xcconfig`（git に入らない）にだけ書きます。見本やテストの会社名・店名は架空のものです。

## ライセンス

MIT ライセンスです。くわしくは [LICENSE](LICENSE) を見てください。
