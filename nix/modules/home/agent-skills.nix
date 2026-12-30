# skill だけでできたものは plugin で包まず、agent-skills-nix で 3 ホストへ直接配る。
# 版は flake.lock で固定し、ホストに取りに行かせない (plugin の外部参照は host ごとに
# 更新の仕方が違い、古い版が残った。gigun-dev/claude-code ADR 0006)。
#
# 配り先はホストが実際に読む場所 (2026-11-13 に使い捨て skill で実測):
#   claude → ~/.claude/skills   (Claude は ~/.agents/skills を読まない)
#   agents → ~/.agents/skills   (Codex は ~/.agents/skills と ~/.codex/skills を読む。
#                                 SKILL.md 単体の symlink は読まない)
#   gemini → ~/.gemini/skills   (agy CLI はここだけ読む)
#
# Why not symlink-tree (既定): rsync --delete で配り先を丸ごと持つので、既に手で置いた
# skill (~/.claude/skills/synced など) を消す。link は
# home-manager が skill ごとに link するので (static な dest が要る)、既存のものと並べて段階的に移せる。
{
  config,
  lib,
  pkgs,
  skillSources,
  ...
}:
let
  home = config.home.homeDirectory;

  source = path: subdir: { inherit path subdir; };

  # Claude と Codex は公式 plugin (cloudflare@cloudflare) で同じ skill を読むので、agy だけに配る。
  cloudflareForAgy =
    lib.mapAttrs
      (_: _: {
        from = "cloudflare";
        agents = [ "gemini" ];
      })
      (
        lib.filterAttrs (_: type: type == "directory") (
          builtins.readDir "${skillSources.cloudflare-skills}/skills"
        )
      );
in
{
  programs.agent-skills = {
    enable = true;

    sources = {
      local = source ../../../agents/skills ".";
      ryoppippi = source skillSources.ryoppippi-dotfiles "agents/skills";
      # gigun-dev/claude-code が正本を持つ skill (pre-push・japanese-tech-writing)。
      gigun = source skillSources.gigun-plugins "skills";
      emil = source skillSources.emil-skills "skills";
      unslop = source skillSources.unslop "skills";
      hallmark = source skillSources.hallmark "skills";
      langfuse = source skillSources.langfuse-skills "skills";
      modern-web-guidance = source skillSources.modern-web-guidance "skills";
      yomiyasu = source skillSources.yomiyasu "skills";
      cloudflare = source skillSources.cloudflare-skills "skills";
      # twostraws の Swift skill は repo 直下の <name>/SKILL.md が本体。<name>/skills/ の下にも
      # 同じ SKILL.md の複製があるので、直下の子だけを探す。
      swift-concurrency = source skillSources.swift-concurrency-skill "." // {
        filter.maxDepth = 1;
      };
      swift-testing = source skillSources.swift-testing-skill "." // {
        filter.maxDepth = 1;
      };
      swiftui = source skillSources.swiftui-skill "." // {
        filter.maxDepth = 1;
      };
    };

    # plugin 版を同時に有効にしない (agy は plugin の skill に名前の区切りを付けないので、
    # 同名の skill が 2 つ並ぶ)。移した plugin は claude-code の marketplace から外してある。
    skills.enable = [
      # コミットメッセージの言語は skill ではなく agents/AGENTS.md に書く (上流と同じ置き場所)。
      "commit"
      "worktree"
      "ask-other-agent"
      "review-loop"
      "blind-test-coder"
      "edit-skills"
      # 無いコマンドは global に入れず comma / nix run で走らせる (agents/shared/tools.md)。
      # 前提の comma は packages.nix の comma-auto-pick。
      "missing-tools"
      "nix-github-rate-limit"
    ]
    ++ lib.optional (!pkgs.stdenv.isDarwin) "clean-storage";
    # ryoppippi の残りの skill (tdd・vitest など) は選んでいないので配らない。
    skills.enableAll = [
      "gigun"
      "emil"
      "unslop"
      "hallmark"
      "langfuse"
      "modern-web-guidance"
      "yomiyasu"
      "swift-concurrency"
      "swift-testing"
      "swiftui"
    ];

    # 本文と worktree の掃除は上流のまま追従し、Pro に溜まるものだけ末尾に足す。
    # 前提の nh-clean daemon は nix/modules/darwin/nh-clean.nix。手で判断する整理は
    # docs/storage-cleanup.md。
    # Linux は上の enable のまま。explicit で手を加えた skill はフォルダへの symlink 1 本では
    # なく実フォルダで置かれ、既存の symlink があると home-manager の link が失敗する
    # (2026-12-23 に Pro で発生。古い symlink を消して通した)。
    skills.explicit =
      cloudflareForAgy
      // lib.optionalAttrs pkgs.stdenv.isDarwin {
        clean-storage = {
          from = "ryoppippi";
          path = "clean-storage";
          packages = [ (pkgs.callPackage ../../packages/stale-temp { }) ];
          rewriteCommands = false;
          # bun のキャッシュは ~/.cache/.bun にあり、同じ本文の「守るもの」と矛盾するので外す。
          # iOS DeviceSupport は実機デバッグで使う世代まで丸ごと消すので外し、
          # clean-storage-darwin.md で古い世代だけ消す。
          transform =
            { original, ... }:
            let
              removed = [
                "`bun pm cache rm`, "
                "`~/Library/Developer/Xcode/iOS DeviceSupport`, "
              ];
            in
            assert lib.assertMsg (lib.all (
              s: lib.hasInfix s original
            ) removed) "agent-skills: 上流の clean-storage の外す行が変わった。transform を見直す";
            "${
              builtins.replaceStrings removed (map (_: "") removed) original
            }\n${builtins.readFile ./clean-storage-darwin.md}";
        };
      };

    targets = {
      claude = {
        enable = true;
        dest = "${home}/.claude/skills";
        structure = "link";
      };
      # Why not link: Codex は SKILL.md 単体の symlink を読まない (skill の
      # ディレクトリごとの symlink と実ファイルは読む。2026-11-13 実測)。link は
      # ファイル単位で張るので、ここだけ skill ごとのディレクトリ symlink になる
      # symlink-tree にする。~/.agents/skills は空なので丸ごと持っても何も消えない。
      # 外部 plugin の skill (REA) は agent-plugins.nix が excludePatterns で同期から外して置く。
      agents.enable = true;
      gemini = {
        enable = true;
        dest = "${home}/.gemini/skills";
        structure = "link";
      };
    };
  };
}
