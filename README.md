# Field（TACHYON Field の業務 iPhone アプリ）

TACHYON Field の仕事を iPhone でするためのアプリです。**使う人ごとに、要る画面だけが出ます。**

- どの画面を出すかは、管理者が Field の Web 管理画面「スマホアプリ」で決めます。会社の標準と、人ごとの設定があります。
- アプリはその設定を読んで、画面を下のタブに並べます。ダッシュボードの中で最後に開いた画面は、アカウントと会社ごとに端末が覚えます。
- 設定は画面を出すかどうかだけです。見てよい・書いてよい範囲は、その人の Field の権限で決まります。

## 画面

| id | 画面 | できること |
| --- | --- | --- |
| `executive-dashboard` | ダッシュボード | 共有された数字や日報を見て、選んだ項目を PDF や Excel で開く。管理者はカードや列、共有先を設定できる |
| `reports` | ダッシュボード内の店舗別の日次 PL | 全店舗の PL を表・PDF・Excel で見る。以前から共有された店舗別の表も開ける |
| `timecard` | 打刻 | 出勤・休憩・退勤を記録し、最近の記録を見る |
| `my-shifts` | シフト | 自分のシフトを 2 週間分見る |
| `work-reports` | 日報 | お店の日報を書いて提出する。送る前の入力は端末に残る |
| `reservations` | 予約 | その日の予約を早い順に見て、電話をかける |

- アプリが知らない id は無視します。API に画面が増えても、古いアプリは壊れません。
- `executive-dashboard` と `reports` は 1 つのタブにまとまります。共有された配置がなく、全店舗の PL やダッシュボードの管理も許可されていない場合は、ほかに画面があればタブを出しません。
- 出す画面が 1 つだけなら、タブを出さずにその画面を開きます。
- 画面が 6 つ以上なら、5 つめからは「その他」の一覧から開きます。
- アプリ内のプレビュー用ファイルは、一覧に戻ったとき・会社を替えたとき・サインアウトしたときに消します。開いたまま終了した場合は、次回の起動時に消します。自分で「ファイル」に保存した書類は残ります。
- アプリに戻ったとき、5 分以上たっていたら設定を読み直します。

画面を足すときは、`AppFeature` に id を足し、`MainView` に画面をつなぎ、Field の API と管理画面にも同じ id を足します。

サインインは Cognito のマネージドログイン（ASWebAuthenticationSession + PKCE）です。トークンは Keychain に入れます。

### 日報をダッシュボードで見る

1. 管理者はダッシュボード右上の設定から「新しく作る」を選びます。最初は「営業日報」が入り、今日の日報が表示されます。
2. 「日報」の名前を押し、表の名前や列の見出し、順序を決めます。店舗名と提出状況は残ります。純売上、客数、売上総額、値引き、返品・返金、取引数、組数、メモ、営業実績への採用を選べます。必要に応じて売上や予算のカードも追加します。
3. 「見る人」と「見せる店舗」を選んで保存します。自分で開くには自分を「見る人」に入れます。店舗を選ばない場合は、本人が閲覧できる全店舗が対象です。
4. 見る人は「今日の報告」の **PDF** または **Excel** を 1 回押します。初期表示を昨日や前月末にしても、ここはタップした日の日本時間で読み直します。同じ画面・営業日なら、ファイルから戻ったときも読み直した数字が表示されます。過去の日を開くには「履歴」を押します。次に開いたときも、会社とアカウントごとに最後に選んだダッシュボードが表示されます。

「複製して作る」を選ぶと、いまのダッシュボードのカード、列の見出しと順序、日付の設定、店舗の絞り込みを使って新しいダッシュボードを作れます。元の共有相手は引き継ぎません。「見る人」を確認してから保存してください。

### 集計表

Web のダッシュボードに載せた集計表（台帳を選び、行・列・期間を設定する表）は、同じダッシュボードのアプリにもそのまま出ます。表ごとの画面は作らないので、表を増やす時はダッシュボードの設定だけで済みます。集計表を開けていない会社では、理由の一言だけを出します。

「新しく作る」の「ふだんの表から作る」では、Excel（.xlsx）・PDF（8ページまで）・Word（.docx）・PNG・JPEGを選べます。4 MBまでのファイルが対象です。「AIで下書きを作る」を押すと、書類をFieldに送って見出しと並びを読み取ります。必要なカードや店舗別の表を選ぶと、日報の後ろに追加できます。元の書式・数式は引き継ぎません。「日報に使う見出し」で、たとえば書類の「ご来店人数」を日報の「客数」に対応させると、その見出しを日報で使えます。選んだ列が先頭に並び、もとの列は後ろに残ります。「日報」で順序や見出しをさらに調整できます。

日報には、確認済みの報告があればその数字を、なければ直近の提出内容を使います。未提出の金額は画面で「未入力」、PDF と Excel では空欄です。0 円で提出した店舗には 0 と表示します。日報入力を許可された人は店舗名を押してその日の日報を開けます。会社全体の残高や今月の売上など、日付を指定できないカードには対象期間を表示します。

日報と「店舗別の売上」を一緒に並べたとき、日報には提出を受けた時点で金額が出ます。「店舗別の売上」は営業実績を使います。確認前の数字を区別するには、日報に「営業実績への採用」の列を追加します。

Excel では選んだ列の順番を保ち、金額と客数を数値で書き出します。PDF では、長文や改行を含むメモを店舗ごとの数字の下にまとめて表示します。

### デモの会社で試す

サインインの画面の「デモの会社で試す」を押すと、登録もパスワードもなしで、架空の飲食店の会社「ひだまりダイニング」（7 店舗）の本物の画面に入れます。Web 版のガイドにある「デモで試す」と同じデモのアカウントです。

- Field の API（`POST /v1/public/demo/login`）がデモのアカウントのトークンを渡します。パスワードはアプリに来ません。
- デモのアカウントが入れるのは、検証環境のデモの会社だけです。入ったら「ひだまりダイニング」をそのまま開きます。ほかのデモの会社は、右上の「会社を切り替える」から選べます。
- デモのトークンはアプリのサインインとは別の窓口のものなので、更新できません。切れたら、同じ入口からもう一度受け取ります。
- 会社の一覧に検証環境を出す設定（`FIELD_SANDBOX_LIST_OPERATOR_ID` / `FIELD_SANDBOX_PLATFORM_ID`）がないと、デモの会社が一覧に出ません。
- 出る画面は、デモの会社の管理者が「スマホアプリ」の設定で決めたものです。
- デモの入口が混んでいるときは「少し待ってから」と出します。使っている途中でトークンをもらい直せなかったときは、サインアウトさせず、つながらなかったときと同じに扱います。
- デモのアカウントがこの端末に残っていれば、ボタンは出さず「この端末のアカウント」から入ります。サインインしたままでも、右上の人のマーク →「デモの会社で試す」で入れます（いまのアカウントは残ります）。

### 集計が届いたときの通知

管理者が Field の「日次速報の配信」で、配信の方法に「スマホアプリ」を選んで人を宛先にすると、その日の集計が届いたときに、その人の iPhone に通知が届きます。押すと、その会社のダッシュボードで対象日の店舗別の日次 PL を開きます。全店舗の PL の許可がない人には、共有されたダッシュボードからその日の報告を表示します。

- 通知を許すかは、ダッシュボードが出る人に、会社を開いたときに 1 回だけ聞きます。
- 許したら、端末の宛先を「アカウント × 会社」ごとに Field に知らせます（`PUT /v1/field/me/mobile-app/push-devices/{宛先}`）。サインアウトすると、その人の分を外します（`DELETE` 同じ所）。
- 通知を使っていない会社（API が 403 を返す）では、何もしません。
- 開発のビルドは APNs の sandbox、TestFlight と App Store のビルドは production に送ってもらいます。
- 通知が開く会社にいまのアカウントで入れないときは、入れるほかのアカウントに切り替えて開きます。ダッシュボードが出ない人には、会社を開くだけです。

### いくつものアカウント

1 台の iPhone で、何人分でもサインインしたままにできます（たとえば、自分の会社用と手伝っている会社用のメールアドレス）。

- 右上の人のマーク →「アカウントを追加」で、いまの人を残したまま別のメールアドレスで入ります。このときはブラウザに残ったサインインを使わず、メールアドレスから入れ直してもらいます。
- 同じメニューでアカウントを押すと、サインインし直さずに切り替わります。最後に使ったアカウントで次も開きます。
- 選んだ会社は、アカウントごとに覚えます。
- サインアウトは、いまのアカウントだけです。ほかのアカウントが残っていれば、そちらに切り替わります。書きかけの日報も、出た人の分だけ消します。
- サインインが切れたアカウントは手元から外し、サインインの画面に戻ります。そこに残りのアカウントが並ぶので、押せばそのまま入れます。
- 1 アカウントだけを持てた版から上げたときは、入っていたアカウントと選んでいた会社をそのまま引き継ぎます。

## 必要なもの

- Xcode 27 以上（CI と TestFlight は iOS 27 SDK でビルドします。アプリは iOS 17 以上で動きます）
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

設定が足りないままビルドすると、アプリは「設定が足りません」と足りない名前を出します。そこから「見本の数字で試す」で、通信なしで架空の会社を開けます。「テスト商事株式会社」にはダッシュボード・打刻・シフト・日報・予約の 5 つのタブが出ます。店舗別の日次 PL はダッシュボードから開きます。「見本食堂合同会社」には打刻・シフト・日報だけが出ます。

## ビルドと実行

Xcode で `FieldExec.xcodeproj` を開き、`FieldExec` スキームで実行します。コマンドでは次のとおりです。

```bash
xcodebuild -project FieldExec.xcodeproj -scheme FieldExec \
  -destination 'platform=iOS Simulator,name=iPhone 17' build
```

### 見本の数字で動かす

サインインなしで画面を確かめるときは、起動引数に `-FieldExecDemo YES` を付けます（Xcode のスキームの Arguments、または `xcrun simctl launch <端末> <アプリの ID> -FieldExecDemo YES`）。Debug ビルドではサインイン画面の「見本の数字で試す（通信なし）」からも開けます。本物の API で試すときは「デモの会社で試す」を使います。見本の会社名・店名・数字はすべて架空です。

通信なしの見本では、端末で作る簡易版の PDF と Excel に未提出の金額を「未入力」と表示します。共有先で表示される帳票のレイアウト、改ページ、数値の空欄は Field の API に接続して確かめてください。

## テスト

```bash
xcodebuild -project FieldExec.xcodeproj -scheme FieldExec \
  -destination 'platform=iOS Simulator,name=iPhone 17' test
```

- `DecodingTests`：API の応答（ダッシュボード・会社の一覧・トークン）の読み方、PKCE、サインインの URL
- `CardLoaderTests`：カードの組み立て（読む API と日付、まとめ読み、見る権限がないとき、読めなかったとき）と数字の見せ方
- `FeatureTests`：出す画面の決まり方、打刻・シフト・予約・日報の動き
- `ReportTests` で履歴の並びや、PDF・Excel の読み方と消し方を検査します。
- `DashboardReportTests` で日報の共有範囲、日本時間の日付、数値と未入力、編集・複製・出力のリクエストを検査します。
- `DashboardTemplateTests` でひな形の読み取りと、日報の見出しの割り当てを検査します。
- `StoreCardTests`：お店の数字のカード（今日の結論・1日の売上・予算の達成率・月末の見込み・前年比・FL比率・利益・気をつけるお店・ランキング・客数）。同じ JSON を Web 版に通した文字と同じになるかを見ます。アプリで描けないカードが「Web 版で見てください」になること
- `StoreDailyPlTests`：店舗別の日次PLの表の読み方と見せ方（未入力・率・差）、デモの入口のトークン、通知から開く所
- `SnapshotTests` でダッシュボード、日報と店舗別の日次 PL を画像に描きます。画面の幅と文字の大きさを変え、今日の報告のボタンと日報の列の収まりも確認します。`TEST_RUNNER_SNAPSHOT_DIR=<フォルダ>` を付けて実行すると、そこに PNG が出ます

## TestFlight で配る

main に入るたびに GitHub Actions の `testflight` がビルドして上げます（文書だけの変更を除く）。ビルド番号は実行の番号です。値と鍵は GitHub の Secrets にだけ置きます。

最初に一度だけ、次をします。

1. App Store Connect の「アプリ」で「新規 App」を作ります。バンドル ID は `Config/Config.xcconfig` の `APP_BUNDLE_ID` と同じものにします。
2. App Store Connect の「ユーザとアクセス」→「統合」で、Admin のチームキーを作り、`.p8` をダウンロードします。配布用の署名を Apple に任せるので、Admin が要ります。
3. `Config/Config.xcconfig` に値を入れ、Secrets に入れます。

   ```bash
   scripts/set-testflight-secrets.sh <AuthKey_XXXX.p8 の場所>
   ```

4. Apple Developer の「Identifiers」で、アプリの ID の「Push Notifications」を有効にし、「Keys」で APNs の鍵（`.p8`）を作ります。鍵は Field の API に登録します（このリポジトリには入れません）。通知の権限は `Config/FieldExec.entitlements` にあり、署名なしのアーカイブにはワークフローで付けます。
5. Actions の `testflight` を手で動かします。終わったら、App Store Connect の「TestFlight」で配る人を足します。

## つくり

Xcode のターゲット名とフォルダ名は、最初の名前の `FieldExec` のままです。ホーム画面に出る名前は「Field」です。

| 場所 | 中身 |
| --- | --- |
| `FieldExec/App` | 設定の読み込み（`AppConfig`）、アプリの状態（`AppModel`）、画面の種類（`AppFeature`）、出す画面の読み込み（`FeaturesModel`）、ダッシュボードの状態（`DashboardModel`）、通知（`PushCenter`・`AppDelegate`） |
| `FieldExec/Auth` | サインイン（`WebSignIn`）、デモの入口（`PublicDemoClient`）、トークンの更新（`SessionStore`）、Keychain |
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
- `GET /v1/field/me/executive-dashboards` で自分に共有されたダッシュボードを読みます。
- `GET /v1/erp/work-reports/overview` で対象日の店舗別の日報を読みます。
- `POST /v1/field/me/executive-dashboards/export` でダッシュボードの PDF・Excel を作ります。
- 管理者は `/v1/erp/executive-dashboards` の GET・POST と `/{id}` の PUT で配置を設定し、`GET /v1/field/iam/users` から閲覧者を選びます。
- `GET /v1/erp/master-control/organization/reports/store-daily-pl`：店舗別の日次PL（JSON で表、`format=pdf` / `xlsx` でファイル）
- `PUT` / `DELETE /v1/field/me/mobile-app/push-devices/{宛先}`：通知の宛先を知らせる・外す
- `POST /v1/public/demo/login`：デモのアカウントのトークン（トークンもヘッダーも付けない）
- `GET /v1/erp/sales-dashboard`：売上・未入金の請求
- `GET /v1/erp/profit-summary`：粗利・粗利率
- `GET /v1/erp/reconciliation/daily-balances`：今日の口座残高
- `GET /v1/erp/master-control/organization/reports/daily-flash`：店舗別の売上（月初から対象日まで）
- `GET /v1/erp/ar-ap/summary`：売掛・買掛
- `GET /v1/storekit/orders`：注文数・新規顧客数
- `GET /v1/erp/reservations`：今日の予約の件数、予約の一覧
- `POST /get_tenants`：入れる会社の一覧

## 秘密の情報について

鍵・社内の URL・テナント ID・メールアドレス・実在の会社名は、このリポジトリに入れません。値は `Config/Config.xcconfig`（git に入らない）にだけ書きます。見本やテストの会社名・店名は架空のものです。

## ライセンス

MIT ライセンスです。くわしくは [LICENSE](LICENSE) を見てください。
