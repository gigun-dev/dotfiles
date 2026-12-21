const model = 'CohereLabs/cohere-transcribe-2.0-nano'
const formats = [txt json srt vtt]

def fail [message: string] {
    print --stderr $"transcribe: ($message)"
    exit 1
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
    if (which mlx_audio.stt.generate | is-empty) {
        fail 'mlx_audio.stt.generate がない。dotfiles の uv/sync-tools.sh で mlx-audio を入れる'
    }

    let format = if $output == null { 'txt' } else { $output | path parse | get extension }
    if $format not-in $formats { fail $"出力の拡張子は ($formats | str join ' / ') のどれか: ($output)" }

    let raw_format = if $format in [srt vtt] { $format } else { 'json' }
    let work = mktemp --directory
    let raw = $work | path join $"out.($raw_format)"

    let succeeded = try {
        ^mlx_audio.stt.generate --model $model --language $language --audio $audio --output-path ($work | path join out) --format $raw_format | ignore
        $raw | path exists
    } catch { false }

    if not $succeeded {
        rm --recursive $work
        fail $"文字起こしに失敗した: ($audio)"
    }

    let text = match $format {
        'txt' => ((open $raw | get segments.text | str trim | str join "\n") + "\n")
        'json' => ((open $raw | merge { language: $language, model: $model } | to json --indent 2) + "\n")
        _ => (open --raw $raw)
    }
    rm --recursive $work

    if $output == null { print --no-newline $text } else { $text | save --force $output }
}
