runner-entrypoint.sh: prepares permissions as root, then drops to runner via gosu.
runner-service.sh: restores registration symlinks, registers only when needed, launches runner and Cargo GC loop.
cargo-cache-gc.py: best-effort idle-only cache maintenance to 5 GiB soft target.
