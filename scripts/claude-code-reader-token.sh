#!/usr/bin/env bash
# claude-code を読むだけの GitHub App の短命 token を標準出力へ出す。
# 鍵・JWT・token は引数に載せない (process list に出るため、curl には stdin で渡す)。
set -euo pipefail
app_id=$1
key=$2
api=https://api.github.com

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
request() {
	printf 'header = "Authorization: Bearer %s"\n' "$jwt" |
		curl -fsS --max-time 30 --config - \
			-H 'Accept: application/vnd.github+json' \
			-H 'X-GitHub-Api-Version: 2022-11-28' "$@"
}

now=$(date +%s)
unsigned=$(printf '{"alg":"RS256","typ":"JWT"}' | b64url).$(
	printf '{"iat":%d,"exp":%d,"iss":"%s"}' "$((now - 60))" "$((now + 540))" "$app_id" | b64url
)
jwt=$unsigned.$(printf '%s' "$unsigned" | openssl dgst -sha256 -sign "$key" -binary | b64url)

installation=$(request "$api/repos/gigun-dev/claude-code/installation" | jq -er .id)
request -X POST "$api/app/installations/$installation/access_tokens" \
	-d '{"repositories":["claude-code"],"permissions":{"contents":"read"}}' | jq -er .token
