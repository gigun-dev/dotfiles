{
  lib,
  writers,
  writeShellScript,
  nushell,
}:
writers.writeNuBin "transcribe" {
  check = writeShellScript "nu-check" ''
    exec ${lib.getExe nushell} --no-config-file --commands "nu-check --debug '$1'"
  '';
} (builtins.readFile ./transcribe.nu)
