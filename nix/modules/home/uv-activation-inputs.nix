# sync-tools.sh と、それが読む 3 ファイルだけを store に写したもの。
# home.activation (dotfiles.nix) と週次更新 (maintenance.nix) が同じ path を指すよう、
# 定義を 1 か所にする。filter で絞るのは uv/ の他のファイルを変えても system の
# 再ビルドを起こさないため。
builtins.path {
  path = ../../../uv;
  name = "uv-activation-inputs";
  filter =
    path: _:
    builtins.elem path (
      map toString [
        ../../../uv
        ../../../uv/sync-tools.sh
        ../../../uv/tools.txt
        ../../../uv/uv.toml
      ]
    );
}
