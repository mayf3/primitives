"""Install one self-contained writing skill into a caller-selected directory."""

import argparse
from pathlib import Path
import sys

PACKAGES = Path(__file__).resolve().parent / "skills"
FILES = {
    "writing-primitives": ("SKILL.md",),
    "natural-chinese-voice": (
        "references/VOICE_TEXTURE.md",
        "references/METHOD.md",
        "references/REVISION.md",
        "SKILL.md",
    ),
}


def read_package(root, name):
    """Accept only the reviewed paths, including their directory components."""
    paths = FILES[name]
    if root.is_symlink() or not root.is_dir():
        raise ValueError("expected an ordinary skill directory")
    expected = set(paths)
    for file in paths:
        expected.update(p.as_posix() for p in Path(file).parents if p != Path("."))
    actual = set()
    for path in root.rglob("*"):
        if path.is_symlink():
            raise ValueError("links are not part of the package")
        relative = path.relative_to(root).as_posix()
        if not (path.is_file() if relative in paths else path.is_dir()):
            raise ValueError("unexpected package member")
        actual.add(relative)
    if actual != expected:
        raise ValueError("incomplete or unexpected package contents")
    return {file: (root / file).read_bytes() for file in paths}


def install(name, parent, check=False):
    if parent.is_symlink() or not parent.is_dir():
        raise ValueError("choose an existing directory for --into")
    if PACKAGES.is_symlink():
        raise ValueError("expected a local package source")
    files = read_package(PACKAGES / name, name)
    target = parent / name
    if not check:
        # Exclusive creation leaves every previous installation untouched.
        target.mkdir()
        # Publish the entry last. An interrupted copy cannot expose a
        # partially written SKILL.md. Never delete an existing directory.
        for file, data in files.items():
            dest = target / file
            if dest.parent != target and not dest.parent.exists():
                dest.parent.mkdir()
            pending = target / ".pending"
            with pending.open("xb") as out:
                out.write(data)
            pending.rename(dest)
    if read_package(target, name) != files:
        raise ValueError("installed files differ from the selected source")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("name", choices=FILES)
    parser.add_argument("--into", type=Path, required=True, help="existing parent directory")
    parser.add_argument("--check", action="store_true", help="compare only, without installing")
    args = parser.parse_args()
    try:
        install(args.name, args.into, args.check)
    except FileExistsError:
        print("FAIL: destination exists; choose a fresh directory or use --check", file=sys.stderr)
        return 1
    except (ValueError, OSError) as exc:
        message = exc.strerror if isinstance(exc, OSError) else str(exc)
        print(f"FAIL: {message}; inspect the selected directory before retrying", file=sys.stderr)
        return 1
    print(f"PASS {args.name}: {len(FILES[args.name])} files match")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
