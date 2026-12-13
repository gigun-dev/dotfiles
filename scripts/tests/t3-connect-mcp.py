"""Exercise the Home Manager helper with a disposable home and the actual Codex merge."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import tomllib


def check(home):
    def run(success=True):
        result = subprocess.run(sys.argv[1:], env=dict(os.environ, HOME=str(home)))
        assert (result.returncode == 0) == success

    run()
    assert not list(home.iterdir())
    source = home / ".config/t3/mcp-url"
    source.parent.mkdir(parents=True)
    source.write_text("https://example.org/mcp")
    run(False)
    assert not (home / ".claude.json").exists()

    skills = home / "ghq/github.com/gigun-dev/claude-code/plugins/t3/skills"
    for skill in ("t3-delegate", "t3-limits"):
        (skills / skill).mkdir(parents=True)
        (skills / skill / "SKILL.md").touch()
    claude = home / ".claude.json"
    claude.write_text('{"projects": {}, "mcpServers": {"other": {}}}')
    codex = home / ".codex/config.toml"
    codex.parent.mkdir()
    codex.write_text('[mcp_servers.other]\ncommand = "other"\n[mcp_servers.t3-code]\ncommand = "old"\n')
    agy = home / ".gemini/config/mcp_config.json"
    agy.parent.mkdir(parents=True)
    agy.write_text('{"mcpServers":{"t3_t3-code":{"disabled":true}}}')
    settings = home / ".claude/settings.json"
    for host in ("first", "second"):
        url = f"https://{host}.t3coderelay.com/mcp"
        source.write_text(url + "\n")
        run()
        assert tomllib.loads(codex.read_text())["mcp_servers"] == {
            "other": {"command": "other"}, "t3-code": {"url": url},
        }
        assert json.loads(claude.read_text()) == {
            "projects": {}, "mcpServers": {"other": {}, "t3-code": {"type": "http", "url": url}},
        }
        assert json.loads(settings.read_text())["enabledPlugins"]["t3@gigun"] is False
        for skill in skills.iterdir():
            assert (home / ".claude/skills" / skill.name).resolve() == skill
            assert (home / ".gemini/skills" / skill.name).resolve() == skill
        servers = json.loads(agy.read_text())["mcpServers"]
        assert servers["t3-code"] == {"serverUrl": url, "disabled": False}
        assert "t3_t3-code" not in servers
        files = (codex, claude, agy, settings)
        before = [p.stat().st_mtime_ns for p in files]
        run()
        assert before == [p.stat().st_mtime_ns for p in files]


with tempfile.TemporaryDirectory() as tmp:
    check(Path(tmp).resolve())
