"""
Offline check: `relate pull` is used only when the relate CLI matches the relate Python library.

A store written by a newer relate can't be opened by an older library ("unsupported snapshot version 9"), and the
what-if and the stuck-orders simulation read the pulled store with the library. So a CLI of another version (or one
whose version can't be read) must fall back to the driver copy. Stand-in CLIs here only answer --version.

  python tests/test_pull_cli_guard_offline.py
"""
import os
import stat
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
for sub in ("agent", "kb", "tests", "sandbox"):
    sys.path.insert(0, str(ROOT / sub))

import relate  # noqa: E402
import pull as pull_mod  # noqa: E402
from test_whatif_offline import VettingAura  # noqa: E402

TMP = Path(tempfile.mkdtemp(prefix="pull-guard-"))
checks = []


def check(name, ok):
    checks.append(bool(ok))
    print(("PASS  " if ok else "FAIL  ") + name)


def fake_cli(name: str, version_text: str, pull_ok: bool = False) -> str:
    """A shell script standing in for the relate CLI. With pull_ok it 'pulls' by leaving a marker file."""
    path = TMP / name
    path.write_text("#!/bin/sh\n"
                    f'if [ "$1" = "--version" ]; then echo "{version_text}"; exit 0; fi\n'
                    + ('if [ "$1" = "pull" ]; then echo "pulled 3 new / 0 reused nodes, 2 new / 0 reused rels"; '
                       'touch "$5.cli-was-used"; exit 0; fi\n' if pull_ok else "")
                    + "exit 1\n")
    path.chmod(path.stat().st_mode | stat.S_IEXEC)
    return str(path)


lib = relate.__version__
aura = VettingAura()

# 1. A newer CLI: driver copy, with a note saying why, and the store opens with this library
os.environ["RELATE_BIN"] = fake_cli("relate-new", "relate 9.9.9")
pull_mod._VERSIONS.clear()
dest = TMP / "newer.rl"
info = pull_mod.pull(dest, aura=aura)
check("a CLI of another version is not used (driver copy instead)", info["method"].startswith("driver"))
check("the result says why", "9.9.9" in info.get("note", "") and lib in info.get("note", ""))
c = relate.connect(str(dest), read_only=True)
check("the copied store opens with this relate library", c.execute("MATCH (n) RETURN count(n) AS n").single()["n"] > 0)
c.close()

# 2. Asking for the CLI explicitly with a mismatched version: a clear error, nothing pulled
try:
    pull_mod.pull(TMP / "explicit.rl", aura=aura, method="cli")
    check("method='cli' with a mismatched CLI raises", False)
except RuntimeError as e:
    check("method='cli' with a mismatched CLI raises, naming both versions", "9.9.9" in str(e) and lib in str(e))

# 3. A CLI whose version can't be read: driver copy
os.environ["RELATE_BIN"] = fake_cli("relate-odd", "something else")
pull_mod._VERSIONS.clear()
info = pull_mod.pull(TMP / "odd.rl", aura=aura)
check("a CLI with an unreadable version is not used", info["method"].startswith("driver") and "version" in info["note"])

# 4. A matching CLI is still used
os.environ["RELATE_BIN"] = fake_cli("relate-same", f"relate {lib}", pull_ok=True)
pull_mod._VERSIONS.clear()
info = pull_mod.pull(TMP / "same.rl", aura=aura)
check("a CLI of the same version is used (relate pull)",
      info["method"] == "relate pull" and (TMP / "same.rl.cli-was-used").exists())

# 5. No CLI at all: driver copy, as before, with no note
del os.environ["RELATE_BIN"]
os.environ["PATH"] = str(TMP / "empty-path")
info = pull_mod.pull(TMP / "none.rl", aura=aura)
check("no CLI: driver copy, no mismatch note", info["method"].startswith("driver") and "note" not in info)

print(f"\n{sum(checks)}/{len(checks)} checks passed")
sys.exit(0 if all(checks) else 1)
