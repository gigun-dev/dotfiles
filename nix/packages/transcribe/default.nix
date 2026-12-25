{
  lib,
  writers,
  writeShellScript,
  nushell,
  callPackage,
  ffmpeg,
  python3Packages,
}:
writers.writeNuBin "transcribe"
  {
    check = writeShellScript "nu-check" ''
      exec ${lib.getExe nushell} --no-config-file --commands "nu-check --debug '$1'"
    '';
  }
  # makeWrapperArgs で包むと、ヘルプに出る名前が .transcribe-wrapped になる。
  ''
    $env.PATH = $env.PATH | prepend [${
      lib.concatMapStringsSep " " (tool: "'${lib.getBin tool}/bin'") [
        (callPackage ../fluidaudio-cli { })
        ffmpeg
        python3Packages.huggingface-hub
      ]
    }]
    ${builtins.readFile ./transcribe.nu}
  ''
