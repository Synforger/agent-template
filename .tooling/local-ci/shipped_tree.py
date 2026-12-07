"""Read the template's listing (`.synced-paths.txt`) and the files it ships under `src/`. Called by
`machine_wide_deps.py`.
"""

from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SYNCED_PATHS_FILE = ROOT / ".synced-paths.txt"
SHIPPED = ROOT / "src"


def load_listing() -> str | None:
    """The text of `.synced-paths.txt` at the repository's root, or None when it is not there."""
    return SYNCED_PATHS_FILE.read_text(encoding="utf-8") if SYNCED_PATHS_FILE.is_file() else None


def expand(path: str) -> list[str]:
    """The shipped files of one listed path, written from the agent's root; a folder gives every file under it."""
    target = SHIPPED / path
    if path.endswith("/"):
        return sorted(str(f.relative_to(SHIPPED)) for f in target.rglob("*") if f.is_file()) if target.is_dir() else []
    return [path] if target.is_file() else []


def load_shipped(path: str) -> str:
    """The text of one shipped file, written from the agent's root (bytes that are not UTF-8 are replaced)."""
    return (SHIPPED / path).read_text(encoding="utf-8", errors="replace")


def load_table(path: str) -> str | None:
    """The text of a shipped declaration table, written from the agent's root, or None when it is not shipped."""
    target = SHIPPED / path
    return target.read_text(encoding="utf-8") if target.is_file() else None
