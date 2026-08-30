#!/usr/bin/env python3
"""Filename-safe source fingerprint for the Bash mutation guard.

`find -printf '%P\\t%T@\\t%s\\n'` is line-based, so a filename containing a newline
splits into two records and the mutation is missed -- a deliberate evasion vector.
It also skips symlinks entirely (`-type f`), so linking an implementation in from
outside a source root went unrecorded.

This walks the configured roots, escapes the path, and includes symlinks as
first-class entries. Output: <escaped-path>\\t<mtime>\\t<size>, one per line, sorted.
"""
import json, os, sys

def esc(p):
    return p.replace("\\", "\\\\").replace("\n", "\\n").replace("\t", "\\t")

def main():
    root = sys.argv[1]
    cfg_path = os.path.join(root, ".claude", "spec-pipeline.json")
    roots, exts = ["src", "lib", "app"], None
    if os.path.isfile(cfg_path):
        try:
            cfg = json.load(open(cfg_path))
            roots = cfg.get("source_roots") or roots
            exts = cfg.get("source_exts")
        except Exception:
            pass
    out = []
    # Source files sitting outside every configured root get zero enforcement and,
    # before this, zero warning -- a repo laid out as server/ or api/ was silently
    # ungated. Record them under a marker so the guard can flag the directory.
    if exts:
        SKIP = {".git", "node_modules", "dist", "build", "out", "target", "vendor",
                "coverage", "docs", "tests", "test", "__tests__", ".claude", ".venv",
                "venv", "__pycache__", ".next", ".cache"}
        rootset = {r.strip("/") for r in roots}
        try:
            for entry in sorted(os.listdir(root)):
                full = os.path.join(root, entry)
                if (not os.path.isdir(full) or entry.startswith(".")
                        or entry in SKIP or entry in rootset):
                    continue
                for dirpath, dirnames, files in os.walk(full):
                    dirnames[:] = [d for d in dirnames if d not in SKIP]
                    for f in files:
                        if "." in f and f.rsplit(".", 1)[-1] in exts \
                           and not any(m in f for m in (".test.", ".spec.")) \
                           and not f.startswith("test_") :
                            rel = os.path.relpath(os.path.join(dirpath, f), root)
                            try: st = os.stat(os.path.join(dirpath, f))
                            except OSError: continue
                            out.append(f"OUTSIDE:{esc(rel)}\t{st.st_mtime}\t{st.st_size}")
        except OSError:
            pass
    for r in roots:
        base = root if r == "." else os.path.join(root, r)
        if not os.path.isdir(base):
            continue
        for dirpath, dirnames, filenames in os.walk(base, followlinks=False):
            dirnames[:] = [d for d in dirnames if d not in (".git", "node_modules", "__pycache__")]
            for name in filenames + [d for d in dirnames if os.path.islink(os.path.join(dirpath, d))]:
                full = os.path.join(dirpath, name)
                rel = os.path.relpath(full, root)
                try:
                    if os.path.islink(full):
                        # A symlink is recorded by its target, so pointing an
                        # implementation in from outside the tree is visible.
                        st = os.lstat(full)
                        out.append(f"{esc(rel)}\t{st.st_mtime}\tLINK:{esc(os.readlink(full))}")
                        continue
                    st = os.stat(full)
                except OSError:
                    continue
                out.append(f"{esc(rel)}\t{st.st_mtime}\t{st.st_size}")
    print("\n".join(sorted(set(out))))

if __name__ == "__main__":
    main()
