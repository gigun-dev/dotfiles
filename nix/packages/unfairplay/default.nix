{
  lib,
  buildGoModule,
  src, # inputs.unfairplay (flake = false)
}:

let
  date = builtins.match "(.{4})(.{2})(.{2}).*" src.lastModifiedDate;
in
buildGoModule (finalAttrs: {
  pname = "unfairplay";
  version = "0-unstable-${lib.concatStringsSep "-" date}";

  inherit src;

  # 上流の Go 依存が変わると CI がハッシュ不一致で落ちる。そのときは出力の got: に差し替える。
  vendorHash = "sha256-c7oQre88gWs8QEZllyoWtxVZH3jGS8Tb1XV4Pm9Co+Y=";
  subPackages = [ "cmd/unfairplay" ];
  env.CGO_ENABLED = "0";
  ldflags = [
    "-s"
    "-w"
    "-X main.version=${finalAttrs.version}+${src.shortRev}"
  ];

  postInstall = ''
    install -Dm644 -t "$out/share/doc/unfairplay" \
      LICENSE LICENSE-DARKPHOENIX.txt LICENSE-MACOSFAIRFREE.txt NOTICE
  '';

  meta = {
    description = "Recover a FairPlay enrollment model and decrypt personalized iOS IPAs";
    homepage = "https://github.com/DrWhax/unfairplay";
    license = [
      lib.licenses.mit
      lib.licenses.asl20
    ];
    platforms = [
      "aarch64-darwin"
      "x86_64-linux"
      "aarch64-linux"
    ];
    mainProgram = "unfairplay";
  };
})
