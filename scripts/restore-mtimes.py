"""Sets each tracked file's modified time to its last commit's time.

A fresh checkout stamps every file with the current time, so the Swift build
would think every file changed and rebuild the restored build folder from
scratch (LibRaw alone takes about five minutes). Run from the repository root.
"""
import os
import subprocess

out = subprocess.run(
    ["git", "log", "--pretty=format:@%ct", "--name-only", "--no-renames"],
    capture_output=True, text=True, check=True,
).stdout
seen = {}
when = 0
for line in out.splitlines():
    if line.startswith("@"):
        when = int(line[1:])
    elif line and line not in seen:
        seen[line] = when
count = 0
for path, t in seen.items():
    if os.path.isfile(path):
        os.utime(path, (t, t))
        count += 1
print(f"Set the modified time of {count} files from git history.")
