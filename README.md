# Field（TACHYON Field の業務 iPhone アプリ）

TACHYON Field の仕事を iPhone でするためのアプリです。**使う人ごとに、要る画面だけが出ます。**

- どの画面を出すかは、管理者が Field の Web 管理画面「スマホアプリ」で決めます。会社の標準と、人ごとの設定があります。
- アプリはその設定を読んで、下のタブに並べます。アプリの側には設定を持ちません。
- 設定は画面を出すかどうかだけです。見てよい・書いてよい範囲は、その人の Field の権限で決まります。

## 画面

| id | 画面 | できること |
| --- | --- | --- |
| `executive-dashboard` | ダッシュボード | 管理者が並べて共有した数字のカードを見る（Web 版の「ダッシュボード」と同じカード・同じ読み方） |
| `reports` | レポート | 管理者が作ったダッシュボードの表と店舗別の日次PL を、日ごとに PDF で見る。つまんで拡大し、Excel で開いたり、ほかの人に送ったりできる |
| `timecard` | 打刻 | 出勤・休憩・退勤を記録し、最近の記録を見る |
| `my-shifts` | シフト | 自分のシフトを 2 週間分見る |
| `work-reports` | 日報 | お店の日報を書いて提出する。送る前の入力は端末に残る |
| `reservations` | 予約 | その日の予約を早い順に見て、電話をかける |

- アプリが知らない id は無視します。API に画面が増えても、古いアプリは壊れません。
- ダッシュボードが 1 つも共有されていない人には、ほかに画面があれば、ダッシュボードのタブを出しません。
- 出す画面が 1 つだけなら、タブを出さずにその画面を開きます。
- 画面が 6 つ以上なら、5 つめからは「その他」の一覧から開きます。
- レポートのファイルは、一覧に戻ったとき・会社を替えたとき・サインアウトしたときに端末から消します。
- アプリに戻ったとき、5 分以上たっていたら設定を読み直します。

画面を足すときは、`AppFeature` に id を足し、`MainView` に画面をつなぎ、Field の API と管理画面にも同じ id を足します。

サインインは Cognito のマネージドログイン（ASWebAuthenticationSession + PKCE）です。トークンは Keychain に入れます。

### デモの会社で試す

サインインの画面の「デモの会社で試す」を押すと、メールアドレスなしで、デモの会社「ひだまりダイニング」（多店舗の飲食店）の本物の画面が開きます。ダッシュボード（社長用・お店の数字）、レポート（店舗別の日次PL）、打刻、シフト、日報が出ます。営業の場での説明や、App Store の審査にも使えます。

- Web 版の「デモアカウントでサインイン」と同じ入口（Field の API の `POST /v1/public/demo/login`）です。パスワードはアプリにも端末にも持たず、API がサインインしてトークンだけを返します。
- このアカウントはデモの会社にだけ入っています。右上の「会社を替える」で、ほかのデモの会社も開けます。
- トークンが切れたら、同じ入口からもらい直します（受け取る refresh token は Web 版のアプリクライアントのものなので、このアプリでは更新に使えません）。
- デモの会社に出す画面は、ひだまりダイニングの Field の「管理 → スマホアプリ」で決めます。

### いくつものアカウント

1 台の iPhone で、何人分でもサインインしたままにできます（たとえば、自分の会社用と手伝っている会社用のメールアドレス）。

- 右上の人のマーク →「アカウントを追加」で、いまの人を残したまま別のメールアドレスで入ります。このときはブラウザに残ったサインインを使わず、メールアドレスから入れ直してもらいます。
- 同じメニューでアカウントを押すと、サインインし直さずに切り替わります。最後に使ったアカウントで次も開きます。
- 選んだ会社は、アカウントごとに覚えます。
- サインアウトは、いまのアカウントだけです。ほかのアカウントが残っていれば、そちらに切り替わります。書きかけの日報も、出た人の分だけ消します。
- サインインが切れたアカウントは手元から外し、サインインの画面に戻ります。そこに残りのアカウントが並ぶので、押せばそのまま入れます。
- 1 アカウントだけを持てた版から上げたときは、入っていたアカウントと選んでいた会社をそのまま引き継ぎます。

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
   | `FIELD_SANDBOX_LIST_OPERATOR_ID` / `FIELD_SANDBOX_PLATFORM_ID` | 検証環境の会社も一覧に出すときのテナント ID（Web 版と同じ値）。空なら本番の会社だけを出す |

設定が足りないままビルドすると、アプリは「設定が足りません」と足りない名前を出します。そこから「見本の数字で試す」で、架空の会社を開けます。「テスト商事株式会社」は 6 つの画面が全部、「見本食堂合同会社」は打刻・シフト・日報だけが出ます。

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
- `FeatureTests`：出す画面の決まり方、打刻・シフト・予約・日報の動き
- `ReportTests`：レポートに並べるダッシュボード、日付の並び、PDF・Excel の読み方と消し方
- `SnapshotTests`：見本の数字で画面を画像に描きます。`TEST_RUNNER_SNAPSHOT_DIR=<フォルダ>` を付けて実行すると、そこに PNG が出ます

## TestFlight で配る

main に入るたびに GitHub Actions の `testflight` がビルドして上げます（文書だけの変更を除く）。ビルド番号は実行の番号です。値と鍵は GitHub の Secrets にだけ置きます。

最初に一度だけ、次をします。

1. App Store Connect の「アプリ」で「新規 App」を作ります。バンドル ID は `Config/Config.xcconfig` の `APP_BUNDLE_ID` と同じものにします。
2. App Store Connect の「ユーザとアクセス」→「統合」で、Admin のチームキーを作り、`.p8` をダウンロードします。配布用の署名を Apple に任せるので、Admin が要ります。
3. `Config/Config.xcconfig` に値を入れ、Secrets に入れます。

   ```bash
   scripts/set-testflight-secrets.sh <AuthKey_XXXX.p8 の場所>
   ```

4. Actions の `testflight` を手で動かします。終わったら、App Store Connect の「TestFlight」で配る人を足します。

## つくり

Xcode のターゲット名とフォルダ名は、最初の名前の `FieldExec` のままです。ホーム画面に出る名前は「Field」です。

| 場所 | 中身 |
| --- | --- |
| `FieldExec/App` | 設定の読み込み（`AppConfig`）、アプリの状態（`AppModel`）、画面の種類（`AppFeature`）、出す画面の読み込み（`FeaturesModel`）、ダッシュボードの状態（`DashboardModel`） |
| `FieldExec/Auth` | サインイン（`WebSignIn`）、トークンの更新（`SessionStore`）、Keychain |
| `FieldExec/API` | API への出入り口（`FieldHTTP`）と応答の形 |
| `FieldExec/Features` | 打刻・シフト・日報・予約・レポートの読み書き |
| `FieldExec/Cards` | カードの定義・数字の読み方（`ExecutiveCardLoader`）・見せ方 |
| `FieldExec/Views` | 画面 |
| `FieldExec/Demo` | 見本の API |

使う API（どれも使う人のトークンと、選んだ会社のヘッダー `x-operator-id` / `x-platform-id` を付けます）：

- `GET /v1/field/me/mobile-app/features`：自分に出す画面
- `GET /v1/erp/hrm/me/attendance`、`POST /v1/erp/hrm/me/{clock-in,break-start,break-end,clock-out}`：打刻
- `GET /v1/erp/hrm/me/shifts`：自分のシフト
- `GET /v1/erp/work-reports/sites`・`/entry`、`POST /v1/erp/work-reports`：日報
- `GET /v1/field/me/executive-dashboards`：自分に共有されたダッシュボード
- `GET /v1/erp/sales-dashboard`：売上・未入金の請求
- `GET /v1/erp/profit-summary`：粗利・粗利率
- `GET /v1/erp/reconciliation/daily-balances`：今日の口座残高
- `GET /v1/erp/master-control/organization/reports/daily-flash`：店舗別の売上（月初から昨日まで）
- `GET /v1/erp/ar-ap/summary`：売掛・買掛
- `GET /v1/storekit/orders`：注文数・新規顧客数
- `GET /v1/erp/reservations`：今日の予約の件数、予約の一覧
- `POST /get_tenants`：入れる会社の一覧

## 秘密の情報について

鍵・社内の URL・テナント ID・メールアドレス・実在の会社名は、このリポジトリに入れません。値は `Config/Config.xcconfig`（git に入らない）にだけ書きます。見本やテストの会社名・店名は架空のものです。

## ライセンス

MIT ライセンスです。くわしくは [LICENSE](LICENSE) を見てください。
