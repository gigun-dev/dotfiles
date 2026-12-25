{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  perl,
}:

# nixpkgs の Swift は展開後 6.6 GiB あるので、手元の Xcode でビルドする。
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "fluidaudio-cli";
  version = "0.18.8";

  src = fetchFromGitHub {
    owner = "FluidInference";
    repo = "FluidAudio";
    tag = "v${finalAttrs.version}";
    hash = "sha256-xqTOJGnC2slH1w0NtGrYMo8a8ANUV20i4zrsinUiVB8=";
  };

  __noChroot = true;
  nativeBuildInputs = [ perl ];

  # 読み上げ用の正規化エンジンは配布済みバイナリで、ビルド中に取得しようとする。使わないので外す。
  postPatch = ''
    mv 'Package@swift-6.2.swift' Package.swift
    perl -0pi -e '
      s/\n\s*\.target\(\s*name: "NemoTextProcessing".*?\)\s*\),//s or die;
      s/\n\s*\.binaryTarget\(.*?\n        \),//s or die;
    ' Package.swift
  '';

  buildPhase = ''
    runHook preBuild
    export HOME=$TMPDIR
    unset DEVELOPER_DIR SDKROOT
    /usr/bin/xcrun swift build --configuration release --product fluidaudiocli \
      --disable-sandbox --disable-default-traits --traits TTS,Diarizer
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 .build/release/fluidaudiocli "$out/bin/fluidaudiocli"
    cp -R .build/release/*.bundle "$out/bin/"
    runHook postInstall
  '';

  dontFixup = true;

  meta = {
    description = "Core ML speech recognition from the command line";
    homepage = "https://github.com/FluidInference/FluidAudio";
    license = lib.licenses.asl20;
    platforms = [ "aarch64-darwin" ];
    mainProgram = "fluidaudiocli";
  };
})
