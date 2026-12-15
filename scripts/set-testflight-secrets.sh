#!/bin/bash
# TestFlight に上げるための値を、このリポジトリの GitHub Secrets に入れる。値は画面に出さない。
# 使い方: scripts/set-testflight-secrets.sh <App Store Connect の鍵 AuthKey_XXXX.p8>
set -euo pipefail
cd "$(dirname "$0")/.."

repo=quantum-box/field-exec-ios
config=Config/Config.xcconfig
key=${1:-}
[ -f "$key" ] || { echo "使い方: $0 <AuthKey_XXXX.p8 の場所>" >&2; exit 1; }
[ -f "$config" ] || { echo "$config がありません。README の「設定の作り方」で作ってください。" >&2; exit 1; }

names=(APP_BUNDLE_ID APP_DEVELOPMENT_TEAM COGNITO_DOMAIN COGNITO_CLIENT_ID COGNITO_REDIRECT_SCHEME
  FIELD_API_HOST FIELD_LIST_OPERATOR_ID FIELD_PLATFORM_ID)
value() { sed -nE "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*([^[:space:]]+).*/\1/p" "$config" | tail -1; }

# 途中まで入った状態にしないよう、先に全部そろっているかを見る。
for name in "${names[@]}"; do
  v=$(value "$name")
  [ -n "$v" ] && [ "$v" != com.example.FieldExec ] || { echo "$config の $name が空です。" >&2; exit 1; }
done
key_id=$(basename "$key" .p8)
key_id=${key_id#AuthKey_}
read -r -p "Issuer ID（App Store Connect の「統合」に出る値）: " issuer
[ -n "$issuer" ] || { echo "Issuer ID が空です。" >&2; exit 1; }

for name in "${names[@]}"; do value "$name" | tr -d '\n' | gh secret set "$name" -R "$repo"; done
printf '%s' "$key_id" | gh secret set ASC_KEY_ID -R "$repo"
printf '%s' "$issuer" | gh secret set ASC_ISSUER_ID -R "$repo"
gh secret set ASC_KEY_P8 -R "$repo" < "$key"
echo "入りました。次: gh workflow run testflight -R $repo"
