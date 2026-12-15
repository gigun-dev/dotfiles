# Pro の手入れを人が居ない時間に回す user agent (Darwin だけ)。
# どれも 1 時間ごとに起きて AC 電源のときだけ動く。nh-clean (nix/modules/darwin/nh-clean.nix) と同じ形。
# uv-tool-upgrade は週 1 回の成功を目標にして、成功するまで毎時やり直す。
{
  config,
  lib,
  pkgs,
  ...
}:
let
  dotfilesPath = "${config.home.homeDirectory}/ghq/github.com/gigun-dev/dotfiles";
  uvActivationInputs = import ./uv-activation-inputs.nix;
  stateDir = "${config.xdg.stateHome}/dotfiles-maintenance";
  logDir = "${config.home.homeDirectory}/Library/Logs";
  system = "${config.home.username}-${pkgs.stdenv.hostPlatform.system}";

  onAcPower = ''
    /usr/bin/pmset -g ps | /usr/bin/head -n 1 | /usr/bin/grep -q "'AC Power'" || exit 0
  '';

  # pull したときの switch を待たせないよう、origin/main のシステムを先にビルドしておく。
  # 結果を out-link (GC root) にするので、nh-clean の GC に消されず pull まで store に残る。
  # nh clean は 7 日より古い root を外すが、その頃には main が進んで root が張り替わっているか、
  # 既に switch 済み (system profile が同じ path を持つ) なので困らない。
  # Why not github: で直接ビルド: pull 後の switch は git+file で評価する。同じ commit でも
  # source の取り方が違うと flake の評価経路が変わるので、手元の clone の commit を指して揃える。
  prefetch = pkgs.writeShellScript "dotfiles-prefetch" ''
    set -eu
    export PATH=${lib.makeBinPath [ pkgs.git ]}:/run/current-system/sw/bin:/usr/bin:/bin
    ${onAcPower}
    mkdir -p ${stateDir}
    git -C ${dotfilesPath} fetch --quiet origin main
    sha=$(git -C ${dotfilesPath} rev-parse refs/remotes/origin/main)
    [ "$(cat ${stateDir}/prefetched-sha 2>/dev/null)" != "$sha" ] || exit 0
    # 既に pull 済みなら switch がビルドしているので要らない。
    if ! git -C ${dotfilesPath} merge-base --is-ancestor "$sha" HEAD; then
      date
      echo "prefetch $sha"
      nice -n 10 nix build --no-write-lock-file \
        "git+file://${dotfilesPath}?ref=refs/remotes/origin/main&rev=$sha#darwinConfigurations.${system}.system" \
        --out-link ${stateDir}/system
    fi
    echo "$sha" > ${stateDir}/prefetched-sha
  '';

  # MCP の `uv run --script` (cman など) がセッション中ずっと ~/.cache/uv の lock を握るので、
  # セッションが全部閉じている時間に当たるまで毎時試す。lock 待ちは timeout で打ち切る
  # (uv は既定で 300 秒待つ。lock を取る前に打ち切るので何も消えていない)。
  # --force は使わない: 実行中の MCP の環境を消しうる。
  uvCachePrune = pkgs.writeShellScript "uv-cache-prune" ''
    set -u
    ${onAcPower}
    mkdir -p ${stateDir}
    stamp=${stateDir}/uv-cache-prune.stamp
    # 1 日 1 回 (20 時間) に絞る。
    [ -z "$(/usr/bin/find "$stamp" -mmin -1200 2>/dev/null)" ] || exit 0
    ${pkgs.coreutils}/bin/timeout 60 ${pkgs.uv}/bin/uv cache prune || exit 0
    date
    touch "$stamp"
  '';

  # 空きが急に減ったとき、どこが増えたかを前の日と比べられるよう、1 日 1 回フォルダごとの
  # 使用量 (allocated) を残す。読み方と注意 (APFS の clone を du は二重に数える) は
  # docs/storage-cleanup.md。
  storageUsage = pkgs.writeShellScript "storage-usage" ''
    set -u
    ${onAcPower}
    out=${logDir}/storage-usage
    mkdir -p "$out"
    today=$(date +%F)
    [ ! -e "$out/$today.tsv" ] || exit 0
    tmp="$out/.$today.tsv"
    {
      /bin/df -k /System/Volumes/Data | /usr/bin/awk 'NR==2 {print "df_avail_kb\t" $4}'
      # 3 階層までの 500MB 以上。TCC で読めないところは数えない (stderr を捨てる)。
      /usr/bin/du -kx -d 3 "$HOME" "$(/usr/bin/getconf DARWIN_USER_TEMP_DIR)" /private/tmp 2>/dev/null \
        | /usr/bin/awk -F '\t' '$1 >= 512000' | /usr/bin/sort -rn
    } > "$tmp" && mv "$tmp" "$out/$today.tsv"
    /usr/bin/find "$out" -name '*.tsv' -mtime +180 -delete
  '';

  # uv/tools.txt の tool を更新する。以前は月曜 12:00 の StartCalendarInterval だったが、2026-11-30 に
  # バッテリー駆動の DarkWake (起きていたのは約 15 秒) で走り、DNS が引けず 3 tool とも失敗した。
  # 失敗すると翌週まで再試行されない。時刻で起こすと、ネットワークの無い時間に当たる。
  # 成功した印 (stamp) から 7 日たつまで毎時やり直す形にした。
  # 通知は失敗のたびではなく、最後の成功から 14 日たったときに 1 日 1 回まで。
  # launchd の PATH は /usr/bin:/bin 程度なので、bark-notify.sh が使う age / jq を store から渡す。
  # Darwin だけ: mini-vm の uv tool は google-colab-cli 1 つで、Bark の秘密は system の
  # agenix (root 管理) にあり home の unit から読めない。WSL は常時起動していない。
  uvToolUpgrade = pkgs.writeShellScript "uv-tool-upgrade" ''
    set -u
    export PATH=${
      lib.makeBinPath [
        pkgs.age
        pkgs.jq
      ]
    }:/usr/bin:/bin
    ${onAcPower}
    mkdir -p ${stateDir}
    stamp=${stateDir}/uv-tool-upgrade.stamp
    notified=${stateDir}/uv-tool-upgrade.notified
    [ -z "$(/usr/bin/find "$stamp" -mmin -10080 2>/dev/null)" ] || exit 0
    date
    out=$(/usr/bin/caffeinate -i env UV_BIN=${pkgs.uv}/bin/uv ${pkgs.bash}/bin/bash "${uvActivationInputs}/sync-tools.sh" --upgrade 2>&1)
    status=$?
    printf '%s\n' "$out"
    if [ "$status" = 0 ]; then
      touch "$stamp"
      exit 0
    fi
    [ -z "$(/usr/bin/find "$stamp" -mmin -20160 2>/dev/null)" ] || exit 0
    [ -z "$(/usr/bin/find "$notified" -mmin -1200 2>/dev/null)" ] || exit 0
    body=$(printf '%s\n' "$out" | grep -E 'upgrade に失敗|Takumi Guard|error' | tail -n 3)
    jq -n --arg message "''${body:-exit $status}"$'\n'"詳細: ${logDir}/uv-tool-upgrade.log" --arg cwd "${dotfilesPath}" \
      '{title: "uv tool upgrade が 14 日成功していない", message: $message, cwd: $cwd}' \
      | "${dotfilesPath}/claude/hooks/bark-notify.sh" --job && touch "$notified"
    exit "$status"
  '';

  hourlyAgent = program: log: {
    enable = true;
    config = {
      ProgramArguments = [ "${program}" ];
      StartInterval = 3600;
      ProcessType = "Background";
      LowPriorityIO = true;
      StandardOutPath = "${logDir}/${log}";
      StandardErrorPath = "${logDir}/${log}";
    };
  };
in
lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
  launchd.agents.dotfiles-prefetch = hourlyAgent prefetch "dotfiles-prefetch.log";
  launchd.agents.uv-cache-prune = hourlyAgent uvCachePrune "uv-cache-prune.log";
  launchd.agents.storage-usage = hourlyAgent storageUsage "storage-usage.log";
  launchd.agents.uv-tool-upgrade = hourlyAgent uvToolUpgrade "uv-tool-upgrade.log";
}
