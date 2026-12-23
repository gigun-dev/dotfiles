# 使い終わった一時フォルダを探す。既定は表示だけで、消すのは --remove に渡したパスだけ。
# エージェントが使用中のものを消さないため、使っていないと確かめられないものは残す。

def session-ids []: nothing -> list<string> {
    [$env.CLAUDE_CODE_SESSION_ID? $env.CODEX_THREAD_ID?] | compact --empty
}

# mktemp が作るフォルダと Claude Code のセッション別フォルダだけを扱う。$TMPDIR の他の
# 中身は macOS やアプリのもので、使用状況をここの確認では判断できない。
def candidates [temp_dir: string, scratch_dir: string]: nothing -> list<string> {
    let temp = if ($temp_dir | path exists) {
        ls --all --full-paths $temp_dir
        | where type == dir and ($it.name | path basename) =~ '^tmp\.[A-Za-z0-9]{6,}$'
        | get name
    } else { [] }
    let scratch = if ($scratch_dir | path exists) {
        ls --all --full-paths $scratch_dir
        | where type == dir
        | get name
        | each {|project|
            ls --all --full-paths $project
            | where type == dir and ($it.name | path basename) =~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
            | get name
        }
        | flatten
    } else { [] }
    $temp | append $scratch
}

def sizes [paths: list<string>]: nothing -> list<record> {
    if ($paths | is-empty) { return [] }
    let result = ^/usr/bin/du -skx ...$paths | complete
    $result.stdout
    | lines
    | parse "{kb}\t{path}"
    | each {|row| {path: $row.path, mb: (($row.kb | str trim | into int) // 1024)} }
}

# 自分を起動したシェルの引数には --remove のパスが入るので、祖先のプロセスは数えない。
def other-commands []: nothing -> list<string> {
    let result = ^/bin/ps -axww -o 'pid=,ppid=,command=' | complete
    if $result.exit_code != 0 { error make {msg: $"ps failed: ($result.stderr | str trim)"} }
    let rows = $result.stdout
    | lines
    | parse --regex '^\s*(?<pid>\d+)\s+(?<ppid>\d+)\s+(?<command>.*)$'
    let parents = $rows | select pid ppid | transpose --header-row --as-record
    let ancestors = generate {|pid|
        let parent = $parents | get --optional $pid
        if $parent == null or $parent == '0' { {out: $pid} } else { {out: $pid, next: $parent} }
    } ($nu.pid | into string)
    $rows | where pid not-in $ancestors | get command
}

def open-paths []: nothing -> list<string> {
    # lsof は読めないファイルが 1 つあるだけで 1 を返すので、終了コードでは失敗を見分けられない。
    let result = ^/usr/sbin/lsof -nP -w -u (^/usr/bin/id -u) -Fn | complete
    let paths = $result.stdout | lines | where ($it | str starts-with 'n/') | str substring 1..
    if ($paths | is-empty) { error make {msg: 'lsof returned no open files'} }
    $paths
}

# 直近に動いたセッションの記録に名前が出てくるなら、次の手順で使う可能性がある。
# このコマンドの出力も記録に残るため、呼び出し元のセッションは除く。
def mentioned [names: list<string>, minutes: int]: nothing -> list<string> {
    let roots = ['~/.claude/projects' '~/.codex/sessions'] | path expand | where ($it | path exists)
    if ($roots | is-empty) or ($names | is-empty) { return [] }
    let own = session-ids
    let found = ^/usr/bin/find ...$roots -type f -name '*.jsonl' -mmin $"-($minutes)" | complete
    if $found.exit_code != 0 { error make {msg: $"cannot list session logs: ($found.stderr | str trim)"} }
    let files = $found.stdout
    | lines
    | where {|file| not ($own | any {|id| $file | str contains $id }) }
    if ($files | is-empty) { return [] }
    let patterns = $names | each {|name| ['-e' $name] } | flatten
    let result = ^rg --no-config --no-filename --only-matching --fixed-strings ...$patterns -- ...$files | complete
    if $result.exit_code > 1 { error make {msg: $"rg failed: ($result.stderr | str trim)"} }
    $result.stdout | lines | uniq
}

def activity [path: string, minutes: int]: nothing -> string {
    let recent = $"-($minutes)"
    # cp -p や clonefile は古い mtime を引き継ぐので ctime も、読むだけの利用のために atime も見る。
    let result = (
        ^/usr/bin/find $path
            '(' -mmin $recent -o -cmin $recent -o -type f -amin $recent ')'
            -print -quit
        | complete
    )
    if ($result.stdout | is-not-empty) { 'recent' } else if $result.exit_code != 0 { 'unknown' } else { 'idle' }
}

def classify [paths: list<string>, hours: int]: nothing -> list<record> {
    if ($paths | is-empty) { return [] }
    let minutes = $hours * 60
    let open = open-paths
    let commands = other-commands
    let names = mentioned ($paths | path basename) $minutes
    let own = session-ids
    $paths | each {|path|
        let name = $path | path basename
        let state = (
            if $name in $own { 'kept: current session' }
            else if ($open | any {|file| $file == $path or ($file | str starts-with $"($path)/") }) { 'kept: open files or working directory' }
            else if ($commands | any {|command| $command | str contains $name }) { 'kept: named by a running process' }
            else if $name in $names { $"kept: named by a session active in the last ($hours)h" }
            else {
                match (activity $path $minutes) {
                    'recent' => $"kept: used in the last ($hours)h"
                    'idle' => $"would remove: idle for ($hours)h"
                    _ => 'kept: cannot verify activity'
                }
            }
        )
        {path: $path, state: $state}
    }
}

# 一時フォルダの使用状況を表示する。--remove を付けると、渡したパスを確認し直して消す。
def main [
    ...paths: string # 消すフォルダ (--remove のときだけ)
    --remove # 渡したパスのうち、今も使われていないものを消す
    --hours: int = 24 # この時間内に使われたものは残す
    --min-mb: int = 100 # 表示する最小サイズ
    --temp-dir: string # 既定は macOS のユーザー用一時フォルダ
    --scratch-dir: string # 既定は Claude Code の一時フォルダ
]: nothing -> nothing {
    if $hours < 1 { error make {msg: '--hours must be at least 1'} }
    if $remove != ($paths | is-not-empty) { error make {msg: 'pass --remove together with the paths to remove'} }

    # lsof は /private を含む実パスで返す。
    let temp = $temp_dir | default { ^/usr/bin/getconf DARWIN_USER_TEMP_DIR | str trim } | path expand
    let scratch = $scratch_dir | default $"/private/tmp/claude-(^/usr/bin/id -u)" | path expand
    let known = candidates $temp $scratch

    if not $remove {
        let sized = sizes $known | where mb >= $min_mb
        classify $sized.path $hours
        | merge $sized
        | sort-by --reverse mb
        | each {|row| print $"($row.state)\t($row.mb) MB\t($row.path)" }
        return
    }

    let targets = $paths | path expand | uniq
    let unknown = $targets | where $it not-in $known
    if ($unknown | is-not-empty) { error make {msg: $"not a temporary folder this command manages: ($unknown | str join ', ')"} }
    # 確認から削除までの間を短くするため、1 件ずつ確認し直す。
    let results = $targets | each {|path|
        let row = classify [$path] $hours | first
        if ($row.state | str starts-with 'kept:') { return $row }
        let result = ^/bin/rm -rf -- $path | complete
        if ($path | path exists) { {path: $path, state: $"error: ($result.stderr | lines | get 0? | default 'still exists')"} } else { {path: $path, state: 'removed'} }
    }
    $results | each {|row| print $"($row.state)\t($row.path)" }
    if ($results | any {|row| $row.state | str starts-with 'error:' }) { exit 1 }
}
