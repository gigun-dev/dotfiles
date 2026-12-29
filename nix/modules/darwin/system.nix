{
  config,
  pkgs,
  lib,
  ...
}:
let
  username = "gigun";
in
{
  # Fonts (home.packages だと macOS が認識しないため fonts.packages で管理)
  fonts.packages = with pkgs; [
    nerd-fonts.jetbrains-mono
  ];

  # Nix settings (ryoppippi pattern)。定期 GC は nh-clean.nix。
  nix.settings = {
    # 通常のビルド中に GC が走ると、まだ世代に紐づかない成果物を消して再取得する。
    # 日常の回収は nh-clean に任せ、空きが少ないときだけ daemon が回収する。
    min-free = 4 * 1024 * 1024 * 1024;
    max-free = 8 * 1024 * 1024 * 1024;
    max-jobs = "auto";
    trusted-users = [
      "root"
      username
    ];
    extra-experimental-features = [
      "nix-command"
      "flakes"
    ];
    always-allow-substitutes = true;
    extra-nix-path = "nixpkgs=flake:nixpkgs";
    extra-substituters = [
      "https://cache.numtide.com"
      "https://gigun.cachix.org"
      "https://cclens.cachix.org"
    ];
    # numtide は署名鍵を 2 本使う。旧 cache.numtide.com-1 だけでは、現在 narinfo に付く
    # niks3.numtide.com-1 の署名が `not signed by any of the keys` で弾かれ、全部ローカルビルドになる。
    # 値を疑うときは numtide/system-manager の flake.nix を見る (flake.lock の narHash と取り違えた前例あり)。
    extra-trusted-public-keys = [
      "cache.numtide.com-1:bf1jVIGj3GBKisevCptOlNXMoMnPkKlkh89RqPsNJWo="
      "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
      "gigun.cachix.org-1:jP3ksvzV3coFUQORcYZOR3repURIK+eYtpMiIMaN788="
      "cclens.cachix.org-1:0QUNU6PuVyf+yXOvg3n1rd3FksBoB3s3/Jty50iKRNQ="
    ];
  };

  # TouchID sudo。reattach (pam_reattach) は tmux / zellij 内でも Touch ID を通すため。
  # watchIdAuth は蓋を閉じた clamshell で Touch ID が使えないときの代替。
  security.pam.services.sudo_local = {
    touchIdAuth = true;
    reattach = true;
    watchIdAuth = true;
  };

  # Xcode CLT auto-install + Tailscale Magic DNS resolver
  system.activationScripts.preActivation.text = ''
    if ! /usr/bin/xcrun -f clang >/dev/null 2>&1; then
      touch /tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress
      PROD=$(/usr/sbin/softwareupdate -l | grep "\*.*Command Line" | tail -n 1 | sed 's/^[^C]* //')
      /usr/sbin/softwareupdate -i "$PROD" --verbose
    fi

    # Tailscale CLI 版は Magic DNS を自動設定しないため手動で resolver を作成
    mkdir -p /etc/resolver
    echo "nameserver 100.100.100.100" > /etc/resolver/ts.net
  '';

  # User
  system.primaryUser = username;
  users.users.${username} = {
    home = "/Users/${username}";
    shell = pkgs.zsh;
  };
  # /etc/shells に nix の zsh を登録 (chsh で login shell に指定可能にする)。
  environment.shells = [ pkgs.zsh ];
  # command-not-found が nixpkgs のどのパッケージかを答える。索引は nix-index-database の
  # module が配る。comma は home.packages の comma-auto-pick。
  programs.nix-index.enable = true;

  programs.zsh = {
    enable = true;
    # /etc/zshrc を骨抜きにして dotfiles の zsh/.zshrc に一本化する (mozumasu pattern)。
    # /etc/zshrc による compinit/bashcompinit/promptinit の二重初期化を避ける。
    enableCompletion = false;
    enableBashCompletion = false;
    promptInit = "";
    interactiveShellInit = lib.mkForce "";
    # /etc/zshenv に書き出される。interactive 起動より早く評価され fork なし。
    # `brew shellenv` の path_helper fork を静的 export で代替。
    shellInit =
      let
        prefix = "/opt/homebrew";
      in
      ''
        export HOMEBREW_PREFIX="${prefix}"
        export HOMEBREW_CELLAR="${prefix}/Cellar"
        export HOMEBREW_REPOSITORY="${prefix}"
        export PATH="${prefix}/bin:${prefix}/sbin''${PATH:+:$PATH}"
        export MANPATH="${prefix}/share/man''${MANPATH:+:$MANPATH}:"
        export INFOPATH="${prefix}/share/info:''${INFOPATH:-}"
        fpath=(${prefix}/share/zsh/site-functions $fpath)
      '';
  };

  # macOS system defaults
  system.defaults = {
    # Dock
    dock = {
      autohide = true;
      show-recents = true;
    };

    # Finder (ryoppippi pattern)
    finder = {
      AppleShowAllExtensions = true;
      AppleShowAllFiles = true;
      ShowPathbar = true;
      ShowStatusBar = true;
      FXEnableExtensionChangeWarning = false;
      FXPreferredViewStyle = "Nlsv"; # List view
    };

    # Global
    NSGlobalDomain = {
      # Keyboard (ryoppippi pattern)
      KeyRepeat = 2;
      InitialKeyRepeat = 25;

      # Disable auto-correct and substitutions
      NSAutomaticCapitalizationEnabled = false;
      NSAutomaticDashSubstitutionEnabled = false;
      NSAutomaticPeriodSubstitutionEnabled = false;
      NSAutomaticQuoteSubstitutionEnabled = false;
      NSAutomaticSpellingCorrectionEnabled = false;

      # Menu bar spacing
      NSStatusItemSpacing = 2;
      NSStatusItemSelectionPadding = 2;
    };

    # スクリーンショットをクリップボードに保存
    CustomUserPreferences."com.apple.screencapture".target = "clipboard";

    # Finder サイドバーを表示
    CustomUserPreferences."com.apple.finder".ShowSidebar = true;

    # "Close windows when quitting an application" を無効化
    CustomUserPreferences.NSGlobalDomain.NSQuitAlwaysKeepsWindows = true;

    # iTerm2: Custom Preferences Folder 機構で repo 内の plist を直接読み書き。
    # ~/Library/Preferences/com.googlecode.iterm2.plist にはこの bootstrap meta key
    # だけ宣言し、本体の設定は dotfiles リポ側 plist が single source of truth。
    # GUI 変更は iTerm2 終了時に repo 側 plist へ書き戻されるので、
    # `git diff iterm2/` で変更内容を確認して commit すれば反映される。
    CustomUserPreferences."com.googlecode.iterm2" = {
      LoadPrefsFromCustomFolder = true;
      PrefsCustomFolder = "/Users/${username}/ghq/github.com/gigun-dev/dotfiles/iterm2";
    };
  };

  # Required for darwin-rebuild
  system.stateVersion = 6;
}
