#!/usr/bin/env python3
"""Mint the reader token against a fake API; no network and no real key."""
import base64
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "claude-code-reader-token.sh"


def decode(part):
    return base64.urlsafe_b64decode(part + "=" * (-len(part) % 4))


class ReaderTokenTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.key = self.base / "key.pem"
        subprocess.run(["openssl", "genrsa", "-out", str(self.key), "2048"], check=True, capture_output=True)
        curl = self.base / "curl"
        curl.write_text(f"#!{shutil.which('bash')}\n" + '''cat > "$FIXTURE/stdin"
printf '%s\\n' "$*" >> "$FIXTURE/args"
[ "${API_STATUS:-0}" = 0 ] || exit "$API_STATUS"
case " $* " in
*/access_tokens*) echo '{"token":"synthetic-token"}' ;;
*) echo '{"id":42}' ;;
esac
''')
        curl.chmod(0o755)

    def run_script(self, **env):
        return subprocess.run([shutil.which("bash"), str(SCRIPT), "123", str(self.key)], capture_output=True, text=True,
                              env=dict(os.environ, PATH=f"{self.base}{os.pathsep}{os.environ['PATH']}",
                                       FIXTURE=str(self.base), **env), timeout=20)

    def test_signs_a_short_lived_jwt_and_requests_read_only_access(self):
        result = self.run_script()
        self.assertEqual((result.returncode, result.stdout), (0, "synthetic-token\n"), result.stderr)
        jwt = (self.base / "stdin").read_text().split("Bearer ")[1].rstrip('"\n')
        header, payload, signature = jwt.split(".")
        claims = json.loads(decode(payload))
        self.assertEqual(claims["iss"], "123")
        self.assertLessEqual(claims["exp"] - claims["iat"], 600)
        public = self.base / "public.pem"
        subprocess.run(["openssl", "rsa", "-in", str(self.key), "-pubout", "-out", str(public)],
                       check=True, capture_output=True)
        (self.base / "signature").write_bytes(decode(signature))
        subprocess.run(["openssl", "dgst", "-sha256", "-verify", str(public),
                        "-signature", str(self.base / "signature")],
                       input=f"{header}.{payload}".encode(), check=True, capture_output=True)
        args = (self.base / "args").read_text()
        self.assertIn('{"repositories":["claude-code"],"permissions":{"contents":"read"}}', args)
        self.assertIn("/app/installations/42/access_tokens", args)
        self.assertNotIn(jwt, args)

    def test_api_failure_prints_no_token(self):
        result = self.run_script(API_STATUS="22")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")


if __name__ == "__main__":
    unittest.main()
