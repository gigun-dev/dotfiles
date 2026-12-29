{
  config,
  pkgs,
  lib,
  llmAgents, # inputs.llm-agents.packages.${system} (flake.nix の extraSpecialArgs)
  cclens, # inputs.cclens.packages.${system}.default (同上)
  t3Limits, # inputs.t3-limits.packages.${system}.default (同上)
  commaWithDb, # inputs.nix-index-database.packages.${system}.comma-with-db (同上)
  unfairplaySrc, # inputs.unfairplay (同上)
  ...
}:
let
  markitdownMcp =
    let
      python = pkgs.python3.override {
        packageOverrides = final: prev: {
          pdfplumber = prev.pdfplumber.overridePythonAttrs (old: {
            nativeCheckInputs = builtins.filter (
              package: (package.pname or "") != "pandas-stubs"
            ) old.nativeCheckInputs;
          });
        };
      };
    in
    pkgs.markitdown-mcp.override { python3Packages = python.pkgs; };
in
{
  home.packages =
    with pkgs;
    [
      # JS / Python runtime
      (
        if stdenv.hostPlatform.isDarwin then
          (import ../../runtime-security/darwin.nix { inherit pkgs; }).node
        else
          nodejs
      )
      (
        if stdenv.hostPlatform.isDarwin then
          (import ../../runtime-security/darwin.nix { inherit pkgs; }).bun
        else
          bun
      )
      # deno は nixpkgs だと rusty-v8 フルビルドで重いため mise に移譲
      pnpm
      uv
      # 素の python3。リポジトリの scripts/*.py や git hooks が `python3` を呼ぶため
      # (macOS の /usr/bin/python3 は CLT の古い版)。ライブラリは足さない: プロジェクトは
      # uv venv / uv run で閉じ、グローバルに pip install しない。
      python3

      # AI
      claude-code # ← claude-code-overlay (ryoppippi)
      # llm-agents は overlay 経由だと自 nixpkgs で再ビルドされ numtide キャッシュに
      # ヒットしないため standalone packages を直接参照 (llmAgents = extraSpecialArgs)。
      llmAgents.opencode
      llmAgents.pi # Pi coding agent。T3 Code の providerInstances からも参照
      # cclens: Claude Code のセッション transcript を解析する診断ツール (Rust)。
      # llm-agents と同じく follows せず standalone 参照で cclens.cachix.org に当てる
      cclens
      # ccstatusline は bunx/npx で足りるため nix pin をやめた (軽量・常駐でない)
      # agent-browser は chrome-devtools-mcp に一本化したため撤去

      # Nix
      # read-only substituterにCLIは不要。no-write方針とprovider/local writer整理を決めるまで
      # Cachixの状態確認用に残し、採用後に利用がなければ削除する。
      cachix
      # age: secrets/*.age を実行時に復号する側で要る (claude/hooks/bark-notify.sh)。
      # NixOS は activation で自動復号するが、macOS には agenix モジュールを入れて
      # いないため、tofu ラッパと同じ「その場で復号して環境変数へ」方式を採っている。
      age
      # sops: agenix から移す候補 (値ごとの暗号化で差分が読め、開発の .env にも使える)。
      # 移行はまだで、先に CLI だけ入れて試す。docs/security.md §5 の 4。
      sops

      # T3 Code の利用上限を読む CLI (nixpkgs follows の standalone package)
      t3Limits

      # Git
      gh
      ghq
      # git worktree。`git wt` の cd 連携は zsh/.zshrc、削除はゴミ箱経由 (programs/git)
      git-wt
      # PR を git-wt の worktree で開く (ryoppippi/dotfiles より移植)
      (callPackage ../../packages/git-wtpr { })
      # `, <command>`: 入れていないコマンドを nixpkgs から 1 回だけ走らせる。エージェントの
      # シェルには端末が無く comma の選択画面が開けないので、候補を自分で選ぶ版を使う。
      (callPackage ../../packages/comma { comma-with-db = commaWithDb; })

      # Search / files
      ripgrep
      fd
      fzf
      eza
      bat
      dust # clean-storage skill が計測に使う
      zoxide
      jq

      # Shell
      zsh
      nushell
      sheldon
      vivid

      # Dev
      mise
      go
      gopls # Claude Code の gopls-lsp plugin が PATH から起動する
      ffmpeg
      # 旧 uv tool から移した Python CLI (nixpkgs にあるものは uv/tools.txt に置かない)。
      yt-dlp
      # Claude Code / Codex の markitdown MCP サーバー。uvx 経由をやめ uv の親プロセスを常駐させない。
      markitdownMcp
      # hf CLI。ライブラリの derivation だが bin/hf は wrap 済みで、home.packages は
      # bin を拾うだけなので依存が profile の Python に漏れない。
      python3Packages.huggingface-hub
      # 研究: BGP の MRT データ。bgpdump は研究室の手順書 (RIPE RIS を `bgpdump -m`) 用、
      # libbgpstream (bgpreader) は今後の主力。後者は nixpkgs に無いので自作。リリースが数年に 1 回なので
      # nixpkgs への upstream (AI 開示・maintainer 登録・テスト追加が要る) はせず、版は手で上げる。
      bgpdump
      (callPackage ../../packages/libbgpstream { })

      # DB client (server は都度 Docker / nix shell で起動)
      mariadb.client # mysql CLI (Oracle MySQL 互換)
      postgresql_17 # psql + サーババイナリ同梱 (常駐させず spot 起動)
      # dbcli: 補完 + ハイライト強化版 CLI (mysql/postgres/sqlite で操作感共通)
      mycli
      pgcli
      litecli
    ]
    ++ lib.optionals (pkgs.stdenv.hostPlatform.isDarwin && pkgs.stdenv.hostPlatform.isAarch64) [
      # setup は Apple Silicon 上の FairPlay enrollment を使う。
      (callPackage ../../packages/unfairplay { src = unfairplaySrc; })
      (callPackage ../../packages/ipatool-security-key { })
      # 文字起こしの入口。モデルの選択はここだけで持つ。
      (callPackage ../../packages/transcribe { })
      # project開発用SOPS暗号文の日常復号。identityはSecure Enclaveに束縛し、
      # 暗号文には別途YubiKey recipientも残す (ADR 0018)。
      age-plugin-se
    ]
    # ゴミ箱の CLI。macOS は標準の /usr/bin/trash があるので Linux だけ入れる (programs/git の wt.remover)。
    ++ lib.optional (!pkgs.stdenv.hostPlatform.isDarwin) trash-cli
    ++ lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
      # iOS / Swift 開発 — darwin 限定
      ipatool # App Store の iPhone / iPad 用 IPA 取得。認証は実行時に行う。
      ipsw
      cocoapods
      xcodegen # project.yml から .xcodeproj 生成
      swiftformat # Swift フォーマッタ
      swiftlint # Swift リンタ
      # Google Cloud SDK (gcloud / gsutil / bq)。Cloud Run デプロイ用。brew cask から移した:
      # CLI は nixpkgs の原則で、cask は brew の python@3.14 を巻き込んでいた。追加 component が
      # 要るときは `gcloud components install` ではなく google-cloud-sdk.withExtraComponents。
      # cask と同じく darwin 限定 (Linux 側で使う予定が無い)。
      (google-cloud-sdk.withExtraComponents [ google-cloud-sdk.components.cloud-sql-proxy ])
      idb-companion # iOS Simulator 自動操作の gRPC companion。CLI 側 fb-idb は nixpkgs に無く uv/tools.txt で宣言
      # YubiKey は Mac に挿して使うので darwin 限定 (mini-vm は無人、WSL には挿さない)。
      yubikey-manager # ykman: Yubico 公式 CLI。型番確認・OTP 無効化・OATH (TOTP)・PIV の設定
      age-plugin-yubikey # age / sops の受信者に YubiKey (PIV) を使う。docs/security.md
    ]
    ++ [
      llmAgents.codex
      # agy (Google Antigravity CLI)。公式バイナリを $out/bin/agy に置くだけでソースビルド無し。
      llmAgents.antigravity-cli

      # Font
      nerd-fonts.jetbrains-mono

      # Editor
      neovim
    ];
}
