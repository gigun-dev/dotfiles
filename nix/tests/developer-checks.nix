{
  pkgs,
  system,
  inputs,
  switchApp,
}:
let
  inherit (pkgs) lib;
  src = ../..;
  python = "${pkgs.python3}/bin/python3";
  fixture = inputs.home-manager.lib.homeManagerConfiguration {
    inherit pkgs;
    modules = [
      ../modules/home/guard.nix
      {
        home.username = "fixture";
        home.homeDirectory = "/tmp/guard-fixture";
        home.stateVersion = "26.05";
        home.file.".zprofile".text =
          inputs.self.darwinConfigurations.gigun-aarch64-darwin.config.home-manager.users.gigun.home.file.".zprofile".text;
      }
    ];
  };
  activationFixture = inputs.home-manager.lib.homeManagerConfiguration {
    extraSpecialArgs = {
      gigunPlugins = import ../gigun-plugins.nix inputs;
    };
    pkgs = pkgs // {
      uv = pkgs.writeTextDir "bin/uv" "fixture";
      bash = pkgs.writeTextDir "bin/bash" "fixture";
    };
    modules = [
      ../modules/home/dotfiles.nix
      ../modules/home/guard.nix
      {
        home.username = "fixture";
        home.homeDirectory = "/tmp/activation-fixture";
        home.stateVersion = "26.05";
      }
    ];
  };
  files = lib.listToAttrs (
    map (file: lib.nameValuePair file.target file) (
      lib.filter (
        file:
        builtins.elem file.target [
          ".npmrc"
          ".bunfig.toml"
          ".config/.bunfig.toml"
          ".config/uv/uv.toml"
          ".config/pip/pip.conf"
          "Library/Application Support/pip/pip.conf"
          ".zprofile"
        ]
      ) (builtins.attrValues fixture.config.home.file)
    )
  );
  declarations = pkgs.writeText "guard-declarations.json" (
    builtins.toJSON {
      files = builtins.mapAttrs (_: file: {
        inherit (file)
          enable
          force
          target
          text
          ;
      }) files;
      cleanup =
        inputs.self.darwinConfigurations.gigun-aarch64-darwin.config.homebrew.onActivation.cleanup;
    }
  );
  # Homebrew は activation (root) ではなく switch 後の brew-bundle (利用者) が揃える。
  # 評価だけで確かめるので、darwin を作れない Linux の CI でも回る。
  # darwin 構成は Pro の 2 つだけ (mini の macOS は Ansible が持つ。docs/mini-ansible.md)。
  homebrewFailures =
    let
      darwin = inputs.self.darwinConfigurations;
      # activation 全文は home-manager の生成物まで辿り、agent-skills-nix の IFD
      # (aarch64-darwin の runCommand を評価中に読む) に当たって Linux の CI で落ちる
      # (2026-11-26 〜 12-15 に main と lock の bot PR が全部 red)。見たいのは nix-darwin 側の
      # activation なので HM の利用者を外して評価する。
      withoutHome =
        c:
        (c.extendModules {
          modules = [ { home-manager.users = lib.mkForce { }; } ];
        }).config;
      pro = withoutHome darwin.gigun-aarch64-darwin;
      maintenance = withoutHome darwin.gigun-aarch64-darwin-runtime-maintenance;
      bundleOf = c: c.system.build.brewBundle;
      # 文字列が store path の context を持つと hasInfix (builtins.match) が受け付けない。
      has =
        needle: text:
        lib.hasInfix (builtins.unsafeDiscardStringContext needle) (
          builtins.unsafeDiscardStringContext text
        );
      hasBundle = has "brew bundle";
    in
    lib.attrNames (
      lib.filterAttrs (_: ok: !ok) {
        "brew-bundle uses the declared Brewfile" =
          (pro.system.build.brewfile.text == pro.homebrew.brewfile)
          && has "brew bundle --file=${pro.system.build.brewfile} --no-upgrade --force-cleanup" (bundleOf pro)
          .text
          && !has "brew bundle cleanup" (bundleOf pro).text
          && !has "brew update" (bundleOf pro).text
          && !has "brew upgrade" (bundleOf pro).text;
        "brew-bundle is linked into the system output" =
          has "ln -s ${lib.getExe (bundleOf pro)} $out/brew-bundle" pro.system.systemBuilderCommands;
        "Pro activation runs no brew bundle" = !hasBundle pro.system.activationScripts.script.text;
        "maintenance runs no brew bundle" =
          maintenance.system.activationScripts.homebrew.text == ""
          && !hasBundle maintenance.system.activationScripts.script.text
          && !hasBundle (bundleOf maintenance).text;
      }
    );
  run =
    name: tests: extra:
    pkgs.runCommand "${name}-tests"
      (
        {
          nativeBuildInputs = [
            pkgs.bash
            pkgs.coreutils
            pkgs.jq
            pkgs.gnused
            pkgs.gnugrep
            pkgs.diffutils
            pkgs.findutils
            pkgs.git
            pkgs.age
            pkgs.openssl
            pkgs.python3
          ];
          TEST_PATH = lib.makeBinPath [
            pkgs.bash
            pkgs.coreutils
            pkgs.jq
            pkgs.gnused
            pkgs.gnugrep
            pkgs.diffutils
            pkgs.findutils
            pkgs.git
            pkgs.age
            pkgs.openssl
            pkgs.python3
          ];
          TEST_BASH = "${pkgs.bash}/bin/bash";
          TEST_SH = "${pkgs.bash}/bin/sh";
          TEST_SYSTEM = system;
        }
        // extra
      )
      ''
            cp -R ${src} repo
            chmod -R u+w repo
            cd repo
            export HOME="$TMPDIR/home"
            mkdir -p "$HOME"
        ${lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
          # guard-apply selects BSD stat flags on Darwin; keep that native utility.
          mkdir test-tools
          ln -s /usr/bin/stat test-tools/stat
          export TEST_PATH="$PWD/test-tools:$TEST_PATH"
        ''}
            ${lib.concatMapStringsSep "\n" (
              test: "${python} -I -S -B -W error scripts/tests/${test}.py"
            ) tests}
            touch "$out"
      '';
in
{
  guard-settings = run "guard-settings" [ "guard-settings" "declarations" ] {
    DECLARATIONS = declarations;
  };
  guard-handoff = run "guard-handoff" [ "guard-handoff" ] {
    HM_TEST_ACTIVATION = "${fixture.activationPackage}/activate";
  };
  # 宣言した mcp_servers.<name> は live の同名の表と混ぜずに置き換え、宣言していない
  # server とキーは残す (暫定の REA 設定が残した args が新しい command に渡らないこと)。
  codex-merge-config =
    pkgs.runCommand "codex-merge-config-tests"
      {
        nativeBuildInputs = [
          pkgs.nushell
          pkgs.gnugrep
        ];
      }
      ''
        cat > template.toml <<'EOF'
        [mcp_servers.rea]
        command = "/nix/store/new-rea-mcp"
        tool_timeout_sec = 420
        EOF
        cat > live.toml <<'EOF'
        model = "kept"

        [mcp_servers.node_repl]
        command = "/app/node_repl"

        # BEGIN dotfiles Codex REA
        [mcp_servers.rea]
        command = "/bin/bash"
        args = ["/nix/store/old-launcher.sh"]
        env = { STALE = "1" }
        tool_timeout_sec = 60
        # END dotfiles Codex REA
        EOF
        nu ${../modules/home/programs/codex/merge-config.nu} template.toml live.toml
        cp live.toml once.toml
        nu ${../modules/home/programs/codex/merge-config.nu} template.toml live.toml
        cmp once.toml live.toml
        grep -qx 'command = "/nix/store/new-rea-mcp"' live.toml
        grep -qx 'tool_timeout_sec = 420' live.toml
        grep -qx 'command = "/app/node_repl"' live.toml
        grep -qx 'model = "kept"' live.toml
        # `! cmd` is exempt from errexit, so a match must fail explicitly.
        if grep -q 'old-launcher\|STALE\|/bin/bash\|dotfiles Codex REA' live.toml; then exit 1; fi
        touch "$out"
      '';
  homebrew-user-bundle = pkgs.runCommand "homebrew-user-bundle-tests" { } (
    if homebrewFailures == [ ] then
      "touch $out"
    else
      ''
        echo ${lib.escapeShellArg (lib.concatStringsSep "\n" homebrewFailures)} >&2
        exit 1
      ''
  );
  setup-routing = run "setup-routing" [ "setup-routing" ] { };
  switch-routing = run "switch-routing" [ "switch-routing" ] {
    SWITCH_APP = switchApp;
    TEST_NU = lib.getExe pkgs.nushell;
  };
  developer-tools =
    run "developer-tools"
      [
        "ci-required-gate"
        "actions-flake-candidates"
        "actions-flake-proposal"
        "actions-github-app-push"
        "actions-langfuse-proposal"
        "execution-context"
        "github-auth-diagnose"
        "harness-boundary-probe"
        "linux-ci-runner"
        "sops-exec-env"
        "sops-env-function"
        "agent-instructions"
        "claude-user-settings"
        "claude-code-reader-token"
        "codex-bridge-refresh"
        "bark-key-cutover"
        "bark-routing"
        "codex-mcp-login"
        "uv-sync-tools"
        "activation-inputs"
        "worktree-write-guard"
      ]
      {
        TEST_SOPS = lib.getExe pkgs.sops;
        TEST_AGE_KEYGEN = "${pkgs.age}/bin/age-keygen";
        TEST_ZSH = lib.getExe pkgs.zsh;
        # 同じsystemのfixtureからactivation textを取る。mini-vmのx86_64-linux
        # generationを参照すると、Darwin checkがLinux derivationをbuildしようとする。
        CLAUDE_ACTIVATION = pkgs.writeText "claude-link-dotfiles" activationFixture.config.home.activation.linkDotfiles.data;
        CLAUDE_SETTINGS_ACTIVATION = pkgs.writeText "claude-configure-settings" activationFixture.config.home.activation.configureClaudeSettings.data;
        CLAUDE_HOME = activationFixture.config.home.homeDirectory;
        UV_ACTIVATION = pkgs.writeText "uv-activation" activationFixture.config.home.activation.syncUvTools.data;
        UV_GUARD = pkgs.writeText "uv-guard" activationFixture.config.xdg.configFile."uv/uv.toml".text;
        LANGFUSE_ENDPOINTS =
          pkgs.writeText "langfuse-endpoints"
            activationFixture.config.xdg.configFile."claude-code/langfuse-endpoints.env".text;
        LANGFUSE_SECRET_DECLARED =
          if
            builtins.hasAttr "claude-code/langfuse.env" activationFixture.config.xdg.configFile
            || builtins.hasAttr ".config/claude-code/langfuse.env" activationFixture.config.home.file
          then
            "1"
          else
            "0";
      };
}
// lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
  zsh-startup = run "zsh-startup" [ "zsh-startup" ] { TEST_ZSH = "/bin/zsh"; };
}
