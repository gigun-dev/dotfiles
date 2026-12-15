"""Apply this host's T3 Connect endpoint after the clients' regular config merges."""

import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import tomllib


def configure(home, nu, merge):
    source = home / ".config/t3/mcp-url"
    if not source.exists():
        return
    url = source.read_text().strip()
    if not re.fullmatch(r"https://[a-z0-9-]+\.t3coderelay\.com/mcp", url):
        raise SystemExit(f"{source}: T3 Connect の MCP URL を1行で指定してください")

    # Claude Code と agy では plugin を外して skill だけを使う。
    skills = home / "ghq/github.com/gigun-dev/claude-code/plugins/t3/skills"
    links = {}
    for name in ("t3-delegate", "t3-limits"):
        if not (skills / name / "SKILL.md").is_file():
            raise SystemExit(f"missing T3 skill: {skills / name}")
        for client in (".claude", ".gemini"):
            link = home / client / "skills" / name
            if not os.path.lexists(link):
                links[link] = skills / name
            elif link.resolve() != (skills / name).resolve():
                raise SystemExit(f"existing skill will not be replaced: {link}")

    changes = {}
    for filename, section, values in [
        (".claude.json", "mcpServers", {"t3-code": {"type": "http", "url": url}}),
        (".claude/settings.json", "enabledPlugins", {"t3@gigun": False}),
        (".gemini/config/mcp_config.json", "mcpServers", {
            "t3-code": {"serverUrl": url, "disabled": False},
        }),
    ]:
        path = (home / filename).resolve()
        config = json.loads(path.read_text()) if path.exists() else {}
        current = config.setdefault(section, {})
        legacy = filename.startswith(".gemini/") and current.get("t3_t3-code") == {"disabled": True}
        if legacy:
            del current["t3_t3-code"]
        if legacy or any(current.get(k) != v for k, v in values.items()):
            current.update(values)
            changes[path] = json.dumps(config, ensure_ascii=False, indent=2) + "\n"

    codex = home / ".codex/config.toml"
    config = tomllib.loads(codex.read_text()) if codex.exists() else {}
    if config.get("mcp_servers", {}).get("t3-code") != {"url": url}:
        with tempfile.NamedTemporaryFile(mode="w", suffix=".toml") as template:
            template.write(f'[mcp_servers.t3-code]\nurl = "{url}"\n')
            template.flush()
            subprocess.run([nu, merge, template.name, codex], check=True)

    for link, target in links.items():
        link.parent.mkdir(parents=True, exist_ok=True)
        link.symlink_to(target)
    for path, content in changes.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as tmp:
            try:
                tmp.write(content.encode())
                tmp.flush()
                os.replace(tmp.name, path)
            finally:
                Path(tmp.name).unlink(missing_ok=True)


if __name__ == "__main__":
    configure(Path.home(), *sys.argv[1:])
