"""Make Bun's absolute cache aliases independent of the fixed-output store path."""
import os
import sys
from pathlib import Path

root = Path(sys.argv[1])
original = sys.argv[2] if len(sys.argv) > 2 else str(root)
for directory, directories, files in os.walk(root, followlinks=False):
    for name in directories + files:
        link = Path(directory) / name
        if link.is_symlink():
            target = os.readlink(link)
            if target.startswith(original + "/"):
                relative = os.path.relpath(root / target[len(original) + 1 :], link.parent)
                link.unlink()
                link.symlink_to(relative)
