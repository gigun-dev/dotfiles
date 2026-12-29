# 検証の入口と範囲

手元と Linux CI の共通入口は `sh scripts/verify.sh`。個別 Python を直接重複実行せず、`nix flake check` が pin された依存を持つ checks を実行し、続けて `nix fmt -- --ci .` を実行する。ESP devShell の既存 IFD があるため全体 check に `--no-build` を付けない。

`.github/actions/setup-nix/action.yaml` が installer の共通設定。非公開の `gigun-dev/claude-code` は、それだけを読める GitHub App の短命 token で取得する(App ID は変数 `CLAUDE_CODE_READER_APP_ID`、鍵は secret `CLAUDE_CODE_READER_APP_PRIVATE_KEY`)。fork の PR には鍵が渡らないので check と build は失敗する。Nix store は Actions cache に保存しない。fork の PR から復元でき、非公開の中身が読めるため。

| check | 対象・境界 |
|---|---|
| guard-settings | 一時 HOME で配置・既存認証保存・秘密非表示・欠損・上書き検知。評価済み Guard と本番 `.zprofile` の内容、cleanup option も検査 |
| guard-handoff | pin された HM の最小 fixture 世代から collision/link helper を読み、一時 HOME の既存ファイル・backup・リンクを検査。世代全体の activation は実行しない |
| setup-routing | bootstrap が本番と同じ routing/preflight 関数を使う。委譲・失敗伝播・凍結ホスト・worktree・backup 衝突を stub で検査。legacy installer は実行しない |
| switch-routing | 評価された共通 switch 本体の実行先を stub に置き換え、引数・終了コード・呼出し順・送信がないことを検査。sudo/rebuild は実行しない |
| developer-tools | 従来 verify.sh にあった execution-context/bridge/login/Bark/uv 等に加え、使い捨てsoftware age identityによるSOPS dotenv / `exec-env --pristine`を公開 fixture で検査。SOPS fixtureは平文非永続化とambient envの除外に加え、復号値が子・孫processへ継承されて同一UID隔離にはならないことも固定する。実 backup・YubiKey・provider・credentialは操作しない。依存は Nix で固定 |
| mini-vm-narrow-mounts | 未適用の共有削減draft。本番宣言がhomeを保持し、純粋評価で拡張したcandidateだけがhomeを除外してtmp/rootを保持すること、Lima field案のpath allowlistと既存tmp tagを検査。実mount・VM停止・起動なし |
| zsh-startup | Darwin のみ。四起動モード・再読込・Nix優先順位・一意性・standalone/未導入 fallback を実 zsh と一時 HOME で検査。OS層・brew・plugin は fixture |

macOS 固有 check は Linux に存在させて skip するのでなく、Darwin checks で明示実行する。常時 CI には載せない (macOS ランナーは Linux の 10 倍課金のため)。Pro 上で下の `nix build` を回すか、`macos-regressions.yaml` を workflow_dispatch で手動実行する。どちらも対象 checks だけを build し、OS設定の全体build/switchをしない。`check` / `build` の既存 job 名は維持する。required status のサーバー側設定はこの変更で操作しない。

限定して実行する例:

```sh
nix build --no-link .#checks.aarch64-darwin.guard-settings .#checks.aarch64-darwin.guard-handoff .#checks.aarch64-darwin.setup-routing .#checks.aarch64-darwin.switch-routing .#checks.aarch64-darwin.zsh-startup
```

HM helper を抽出できない場合や監査済みの global zshenv の構造が変わった場合は失敗させる。実 HOME の collision check は自動 checks に含めない。実機適用・サービス・ネットワーク・実 credential の検証とは区別する。

新規 Nix module/script は Git flake に含まれる必要があるため、適用・check 前に作成した対象ファイルだけを stage する。無関係な staged 変更は混ぜない。
