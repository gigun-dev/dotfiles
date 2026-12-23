{
  lib,
  writers,
  writeShellScript,
  nushell,
}:
writers.writeNuBin "stale-temp" {
  check = writeShellScript "nu-check" ''
    exec ${lib.getExe nushell} --no-config-file --commands "nu-check --debug '$1'"
  '';
} (builtins.readFile ./stale-temp.nu)
