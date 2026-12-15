{
  lib,
  stdenv,
  fetchurl,
  pkg-config,
  wandio,
  curl,
  rdkafka,
  sqlite,
}:

let
  # nixpkgs の wandio は curl なしでビルドされ http_open_hdrs を持たない。libbgpstream の
  # configure はこれを必須にし、broker や RIS/RouteViews の取得も HTTP 経由なので curl を足す。
  # この wandio は libbgpstream の中だけで使うため、他パッケージのキャッシュヒットは崩れない。
  wandioHttp = wandio.overrideAttrs (old: {
    buildInputs = old.buildInputs ++ [ curl ];
  });
in
stdenv.mkDerivation (finalAttrs: {
  pname = "libbgpstream";
  version = "2.3.0";

  # GitHub の tag archive ではなく release tarball を使う: lib/formats/libparsebgp が submodule で、
  # tag archive には入らない。
  src = fetchurl {
    url = "https://github.com/CAIDA/libbgpstream/releases/download/v${finalAttrs.version}/libbgpstream-${finalAttrs.version}.tar.gz";
    hash = "sha256-xr4sdh7SFu3COoVAml3jY5FyvELbEVyFdMIQis50gaQ=";
  };

  # configure の wandio HTTP 検査は broker.bgpstream.caida.org へ実際に接続する。sandbox では落ち、
  # sandbox なしでもネットワーク状態で結果が変わるので接続だけ外す (HTTP 対応自体は直前の
  # AC_CHECK_LIB(http_open_hdrs) が見ている)。
  # configure.ac を直して autoreconf する案はボツ: 新しい autoconf が -std=gnu23 を選び、
  # common/libpatricia の `void (*func)()` が C23 では引数ゼロ扱いになってコンパイルできない。
  # 同梱の configure は既定が C11 以上のコンパイラに -std を付けないので、gcc 15 (Linux) では
  # 既定の gnu23 になり同じ箇所で落ちる (2026-12-09 〜)。clang (darwin) は既定が gnu17。
  # どちらでも同じ規格でビルドするよう明示する。
  env.NIX_CFLAGS_COMPILE = "-std=gnu17";

  postPatch = ''
    substituteInPlace configure \
      --replace-fail 'wandio_create("https://broker.bgpstream.caida.org/v2/meta/projects")' 'NULL' \
      --replace-fail 'return (file == NULL);' 'return 0;'
  '';

  strictDeps = true;
  nativeBuildInputs = [ pkg-config ];
  buildInputs = [
    wandioHttp
    curl
    rdkafka
    sqlite
  ];

  configureFlags = [ "--without-doxygen" ];
  enableParallelBuilding = true;

  passthru.wandio = wandioHttp;

  meta = {
    description = "Library and tools (bgpreader) for live and historical BGP data analysis";
    homepage = "https://bgpstream.caida.org/";
    changelog = "https://github.com/CAIDA/libbgpstream/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.bsd2;
    mainProgram = "bgpreader";
    platforms = lib.platforms.unix;
  };
})
