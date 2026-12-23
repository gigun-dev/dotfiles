{ lib, pkgs, ... }:
let
  server = {
    command = "/Applications/Device MCP.app/Contents/MacOS/device-mcp";
    args = [ ];
  };
  codex = (pkgs.formats.toml { }).generate "device-mcp.toml" { mcp_servers.device-mcp = server; };
in
{
  home.activation.configureDeviceMcp = lib.mkIf pkgs.stdenv.hostPlatform.isDarwin (
    lib.hm.dag.entryAfter [ "configureT3ConnectMcp" ] ''
      if [ -x ${lib.escapeShellArg server.command} ]; then
        $DRY_RUN_CMD ${lib.getExe pkgs.nushell} ${./codex/merge-config.nu} ${codex} "$HOME/.codex/config.toml"
        if [ -z "''${DRY_RUN_CMD:-}" ]; then
          (
            umask 077
            file="$HOME/.claude.json"
            tmp=$(mktemp "$file.XXXXXX")
            trap '[ ! -e "$tmp" ] || unlink "$tmp"' EXIT
            if [ -f "$file" ]; then cat "$file"; else echo '{}'; fi |
              ${lib.getExe pkgs.jq} --argjson server ${lib.escapeShellArg (builtins.toJSON server)} \
                '.mcpServers."device-mcp" = $server' > "$tmp"
            if [ -s "$tmp" ] && ! cmp -s "$file" "$tmp"; then
              mv "$tmp" "$file"
            fi
          )
        fi
      fi
    ''
  );
}
