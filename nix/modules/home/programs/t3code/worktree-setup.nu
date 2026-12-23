# T3 Code が worktree を作った・作り直した直後に、その端末で動く。lockfile のとおりに依存を入れる。
# 誰も見ていない所で動くので、信頼する持ち主の repo に限り、package の install script は動かさない。
# git 依存も断る: repo の .npmrc は git の実行ファイルを差し替えられ、--ignore-scripts では止まらない。
const TRUSTED = [gigun-dev realbind]
const INSTALLS = [
  [lockfile command];
  ["bun.lock" [bun install --frozen-lockfile --ignore-scripts]]
  ["package-lock.json" [npm ci --ignore-scripts --allow-git=none]]
]

def main [] {
  let origin = do { ^git remote get-url origin } | complete | get stdout | str trim
  let owner = $origin
    | parse --regex '^(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)(?<owner>[^/]+)/[^/]+$'
    | get --optional 0.owner
  if $owner not-in $TRUSTED {
    print $"依存は入れない: 信頼する持ち主の repo ではない \(($origin)\)"
    return
  }
  for install in ($INSTALLS | where {|i| $i.lockfile | path exists }) {
    if (which $install.command.0 | is-empty) { continue }
    run-external ...$install.command
  }
}
