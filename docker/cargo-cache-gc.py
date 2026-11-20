#!/usr/bin/env python3
"""Best-effort 5 GiB idle-time cap for Cargo registry/git caches.

No running Runner.Worker may be present when pruning.  Not a filesystem quota.
"""
import fcntl
import os
from pathlib import Path
import shutil
import sys

ROOT = Path(os.environ.get('CARGO_HOME', '/opt/cargo'))
LIMIT = int(os.environ.get('CARGO_CACHE_MAX_BYTES', str(5 * 1024**3)))
TARGET = int(LIMIT * 0.90)  # hysteresis: reclaim to 90% when above limit


def job_running():
    proc = Path('/proc')
    for pid in proc.iterdir():
        if not pid.name.isdigit():
            continue
        try:
            cmd = (pid / 'cmdline').read_bytes().replace(b'\0', b' ')
        except (OSError, PermissionError):
            continue
        if b'Runner.Worker' in cmd:
            return True
    return False


def disk_usage(path):
    if path.is_symlink():
        return 0
    if path.is_file():
        try:
            return path.stat().st_size
        except FileNotFoundError:
            return 0
    total = 0
    for base, dirs, files in os.walk(path, followlinks=False):
        dirs[:] = [d for d in dirs if not (Path(base) / d).is_symlink()]
        for name in files:
            p = Path(base) / name
            try:
                if not p.is_symlink():
                    total += p.stat().st_size
            except FileNotFoundError:
                pass
    return total


def candidates():
    # Delete only complete package archives, extracted package directories,
    # git repositories/checkouts, or whole index directories.  Never remove
    # rustup toolchains, Cargo executables, or Cargo's GC bookkeeping files.
    for rel, mode in (
        ('registry/cache', 'files'),
        ('registry/src', 'parents'),
        ('git/checkouts', 'children'),
        ('git/db', 'children'),
        ('registry/index', 'children'),
    ):
        p = ROOT / rel
        if not p.is_dir():
            continue
        if mode == 'files':
            for registry in p.iterdir():
                if registry.is_dir() and not registry.is_symlink():
                    for item in registry.iterdir():
                        if item.is_file() and not item.is_symlink() and item.suffix == '.crate':
                            yield item
        elif mode == 'parents':
            for registry in p.iterdir():
                if registry.is_dir() and not registry.is_symlink():
                    for item in registry.iterdir():
                        if item.is_dir() and not item.is_symlink():
                            yield item
        else:
            for item in p.iterdir():
                if item.is_dir() and not item.is_symlink():
                    yield item


def main():
    ROOT.mkdir(parents=True, exist_ok=True)
    with (ROOT / '.runner-cache-maintenance.lock').open('a+') as f:
        try:
            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print('[cargo-gc] another maintenance process is running')
            return
        if job_running():
            print('[cargo-gc] active Runner.Worker found; skip')
            return
        before = disk_usage(ROOT / 'registry') + disk_usage(ROOT / 'git')
        if before <= LIMIT:
            print(f'[cargo-gc] {before / 1024**3:.2f} GiB / {LIMIT / 1024**3:.2f} GiB; no action')
            return
        entries = []
        for p in candidates():
            try:
                st = p.stat()
                size = disk_usage(p)
            except FileNotFoundError:
                continue
            # atime is only a hint, and might be disabled by the filesystem.
            entries.append((max(st.st_atime, st.st_mtime), str(p), p, size))
        entries.sort(key=lambda x: (x[0], x[1]))
        remaining = before
        for _, _, path, size in entries:
            if remaining <= TARGET:
                break
            if job_running():
                print('[cargo-gc] job started; stop immediately')
                break
            try:
                if path.is_dir():
                    shutil.rmtree(path)
                else:
                    path.unlink()
                remaining -= size
            except OSError as exc:
                print(f'[cargo-gc] unable to remove {path}: {exc}', file=sys.stderr)
        after = disk_usage(ROOT / 'registry') + disk_usage(ROOT / 'git')
        print(f'[cargo-gc] {before / 1024**3:.2f} -> {after / 1024**3:.2f} GiB (limit {LIMIT / 1024**3:.2f} GiB)', flush=True)
        if after > LIMIT:
            print('[cargo-gc] warning: remaining cache exceeds limit', file=sys.stderr)


if __name__ == '__main__':
    main()
