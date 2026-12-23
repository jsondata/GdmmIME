"""Create a developer archive containing source files only, with no local profile."""
from pathlib import Path
import plistlib
import stat
import tempfile
import zipfile

base = Path(__file__).resolve().parent
version = plistlib.loads((base / "Resources/Info.plist").read_bytes())["CFBundleShortVersionString"]
dest = base / "dist"
dest.mkdir(exist_ok=True)
filename = "GdmmIME-{}-Source.zip".format(version)
scripts = [".gitignore", "README.md", "build.sh", "compile-frontend.sh", "package.sh", "release.sh",
           "install.sh", "test.sh", "source-archive.py", "打开偏好设置.command"]
paths = [base / path for path in scripts]
allowed = {
    "Sources": {".swift", ".m", ".c", ".patch"},
    "Tests": {".swift", ".m", ".c", ".sh", ".py"},
    "Resources": {".plist", ".strings", ".tsv", ".yaml"},
    "Licenses": {".txt"},
    "Packaging": {".plist", ".html", ".command"},
}
for folder, extensions in allowed.items():
    for path in sorted((base / folder).rglob("*")):
        if path.name.startswith(".") or not path.is_file():
            continue
        if path.suffix in extensions or path.name in ("preinstall", "postinstall"):
            paths.append(path)

with tempfile.TemporaryDirectory(dir=dest) as temp:
    archive = Path(temp) / filename
    with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED) as output:
        for path in paths:
            if path.resolve() != path or not stat.S_ISREG(path.stat().st_mode):
                raise ValueError(path)
            output.write(path, "GdmmIME/" + str(path.relative_to(base)))
    with zipfile.ZipFile(archive) as bundle:
        if bundle.testzip() is not None:
            raise IOError("corrupt source zip")
        for key in ("Sources/Patches/SquirrelPanel.patch", "Sources/Patches/SquirrelView.patch",
                    "Sources/CandidateGlyphCoverage.swift", "Sources/ContextModel.swift",
                    "Resources/gdmm_exact.schema.yaml", "Resources/gdmm_wubi.schema.yaml",
                    "Resources/gdmm_mixed.schema.yaml", "Resources/gdmm_mixed_exact.schema.yaml",
                    "Packaging/Scripts/preinstall", "Packaging/Scripts/postinstall", "Licenses/Squirrel-LICENSE.txt"):
            bundle.getinfo("GdmmIME/" + key)
    archive.replace(dest / filename)
print(dest / filename)
