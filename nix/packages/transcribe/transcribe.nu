# transcribe アプリ (Mac) の SharedModel.nano と揃え、共有キャッシュの同じファイルを使う。
const model = 'FluidInference/cohere-transcribe-2.0-nano-coreml'
const revision = 'e7abe35295a4d6e7cea3d8c81655f7223f10b31f'
const formats = [txt json srt vtt]

def fail [message: string] {
    print --stderr $"transcribe: ($message)"
    exit 1
}

def recognize [audio: string, directory: string, language: string, options: list<string> = []] {
    let result = ^fluidaudiocli cohere-transcribe $audio --model 2.0-nano --model-dir $directory --language $language --skip-silent --timestamps ...$options | complete
    if $result.exit_code != 0 { fail $"文字起こしに失敗した: ($result.stderr | str trim)" }
    let lines = $result.stdout | lines
    let timed = '^\[ *(?<start>[\d.]+) - *(?<end>[\d.]+)\] (?<word>.*)$'
    {
        text: ($lines | where $it !~ $timed | str join "\n" | str trim)
        words: ($lines | parse --regex $timed | update start { into float } | update end { into float })
        capped: ($result.stderr | parse --regex 'hit the decode cap: (?<count>\d+)' | get count | append '0' | first | into int)
    }
}

# 時刻の付かない句読点があるので、単語をつなぐのではなく本文を切り分ける。
def segment [text: string, words: table, duration: float] {
    if ($text | is-empty) { return [] }
    mut found = []
    mut cursor = 0
    for word in $words {
        let needle = $word.word | str trim
        if ($needle | is-empty) { continue }
        let at = $text | str index-of $needle --range $cursor..
        if $at < 0 { continue }
        $found = $found | append { at: $at, start: $word.start, end: $word.end }
        $cursor = $at + ($needle | str length)
    }
    if ($found | is-empty) { return [{ text: $text, start: 0.0, end: $duration, duration: $duration }] }

    let total = $text | str length
    let first = $found | first
    mut result = []
    mut open = { from: 0, start: $first.start, end: $first.end }
    for word in ($found | skip 1) {
        let spoken = $text | str substring $open.from..<$word.at | str trim
        if ($spoken =~ '[。？?!！.]$') or $word.start - $open.end >= 0.8 {
            $result = $result | append { text: $spoken, start: $open.start, end: $open.end }
            $open = { from: $word.at, start: $word.start, end: $word.end }
        } else {
            $open.end = $word.end
        }
    }
    $result
    | append { text: ($text | str substring $open.from..<$total | str trim), start: $open.start, end: $open.end }
    | insert duration { $in.end - $in.start }
}

def clock [seconds: float, separator: string] {
    let ms = $seconds * 1000 | math round
    let pad = {|value width| $value | fill --alignment right --character '0' --width $width }
    $"(do $pad ($ms // 3600000) 2):(do $pad ($ms // 60000 mod 60) 2):(do $pad ($ms // 1000 mod 60) 2)($separator)(do $pad ($ms mod 1000) 3)"
}

# 音声を文字起こしする。
#
# 出力形式は --output の拡張子 (txt / json / srt / vtt) で決まる。省略すると本文を標準出力へ書く。
# json には使ったモデル名 (model) と言語 (language) も入る。
def main [
    audio: path # 音声ファイル
    --output (-o): path # 出力先。親ディレクトリが必要
    --language (-l): string = 'ja' # 言語コード
] {
    if not ($audio | path exists) { fail $"音声ファイルがない: ($audio)" }
    let format = if $output == null { 'txt' } else { $output | path parse | get extension }
    if $format not-in $formats { fail $"出力の拡張子は ($formats | str join ' / ') のどれか: ($output)" }

    let download = ^hf download $model --revision $revision --include 'q8/*' --format json | complete
    if $download.exit_code != 0 { fail $"モデルを取得できない: ($download.stderr | str trim)" }
    let directory = $download.stdout | from json | get path | path join q8

    let work = mktemp --directory
    let wave = $work | path join audio.wav
    let converted = ^ffmpeg -nostdin -loglevel error -i $audio -vn -ac 1 -ar 16000 -c:a pcm_s16le $wave | complete
    if $converted.exit_code != 0 {
        rm --recursive $work
        fail $"音声を読めない: ($converted.stderr | str trim)"
    }
    let duration = (ls $wave | get 0.size | into int) / 32000.0

    # 上限まで終わらない区間は、同じ語の繰り返しから抜けられていない。常に抑えると、実際に繰り返した発言も消える。
    let first = recognize $wave $directory $language
    let result = if $first.capped == 0 { $first } else {
        let retried = recognize $wave $directory $language [--no-repeat-ngram '8']
        if $retried.capped < $first.capped { $retried } else { $first }
    }
    rm --recursive $work

    let segments = segment $result.text $result.words $duration
    let text = match $format {
        'txt' => (($segments.text | str join "\n") + "\n")
        'json' => (({ text: $result.text, segments: $segments, language: $language, model: $model } | to json --indent 2) + "\n")
        'srt' => ($segments | enumerate | each { $"($in.index + 1)\n(clock $in.item.start ',') --> (clock $in.item.end ',')\n($in.item.text)\n\n" } | str join)
        'vtt' => ("WEBVTT\n\n" + ($segments | each { $"(clock $in.start '.') --> (clock $in.end '.')\n($in.text)\n\n" } | str join))
    }

    if $output == null { print --no-newline $text } else { $text | save --force $output }
}
