#!/usr/bin/env python3
"""Looks for things that must not be published: personal media, indexes, local paths and secrets.

Usage: scripts/check-release.py PATH...   (folders or .zip archives; exit code 1 when something is found)
Without arguments it checks the files Git would publish.
"""
import hashlib, pathlib, re, subprocess, sys, zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
MEDIA = {".jpg", ".jpeg", ".png", ".heic", ".heif", ".gif", ".tif", ".tiff", ".webp", ".mov", ".mp4", ".m4v", ".avi", ".mkv", ".aae"}
ALLOWED_MEDIA = {hashlib.sha256(p.read_bytes()).hexdigest()
                 for folder in ("demo-media", "docs/images") for p in (ROOT / folder).glob("*") if p.suffix.lower() in MEDIA}
FORBIDDEN = re.compile(r"\.(sqlite(-wal|-shm)?|db|p8|p12|pfx|cer|key|pem|mobileprovision|pdb)$|(^|/)\.env|\.photoslibrary|(^|/)PROGRESS\.md$|(^|/)\.DS_Store$", re.I)
# Build machines of third parties leave their own paths in binaries; those are not ours.
THIRD_PARTY_USERS = {b"runner", b"runneradmin", b"vsts", b"cloudtest", b"user", b"username", b"you", b"name", b"appveyor", b"contributorsuser", b"shared", b"public", b"default"}
HOME_PATH = re.compile(rb"(?:/Users/|/home/|[A-Za-z]:\\Users\\)([A-Za-z0-9_.\-]{2,40})(?=[/\\])")
SECRET = re.compile(rb"-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----|\bgh[pousr]_[A-Za-z0-9]{36}\b|\bgithub_pat_[A-Za-z0-9_]{60,}|\bhf_[A-Za-z0-9]{34}\b|\bAKIA[0-9A-Z]{16}\b|\bsk-[A-Za-z0-9_\-]{40,}")
EMAIL = re.compile(rb"\b[A-Za-z0-9._%+\-]+@(?:gmail|icloud|outlook|hotmail|yahoo|mail|yandex|proton)\.[a-z]{2,4}\b")
THIRD_PARTY_TEXT = re.compile(r"licenses/|\.onnx$|weight\.bin$|tokenizer\.json$|onnxruntime|NOTICES", re.I)


def check(name, data):
    if FORBIDDEN.search(name): yield "forbidden file type"
    if pathlib.PurePosixPath(name).suffix.lower() in MEDIA and hashlib.sha256(data).hexdigest() not in ALLOWED_MEDIA:
        yield "media file that is not in demo-media"
    for text in (data, data.replace(b"\0", b"")):  # the second form finds UTF-16 strings
        for user in {m.lower() for m in HOME_PATH.findall(text)} - THIRD_PARTY_USERS:
            if user == b"eric" and "SQLitePCLRaw" in name: continue  # the author of that library
            yield f"home folder path of {user.decode()!r}"
        if SECRET.search(text): yield "looks like a secret"
        if not THIRD_PARTY_TEXT.search(name) and EMAIL.search(text): yield "personal e-mail address"


def files(paths):
    if not paths:
        listed = subprocess.run(["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"], cwd=ROOT, capture_output=True, check=True)
        for name in filter(None, listed.stdout.decode().split("\0")):
            if (ROOT / name).exists(): yield name, (ROOT / name).read_bytes()
    for path in map(pathlib.Path, paths):
        if path.suffix == ".zip":
            with zipfile.ZipFile(path) as archive:
                for entry in archive.infolist():
                    if not entry.is_dir(): yield f"{path.name}:{entry.filename}", archive.read(entry)
        else:
            for file in path.rglob("*"):
                if file.is_file(): yield file.relative_to(path).as_posix(), file.read_bytes()


count, problems = 0, []
for name, data in files(sys.argv[1:]):
    count += 1
    problems += [f"{name}: {problem}" for problem in dict.fromkeys(check(name, data))]
    # The repository holds text and the demo media, nothing else.
    if not sys.argv[1:] and b"\0" in data and pathlib.PurePosixPath(name).suffix.lower() not in MEDIA:
        problems.append(f"{name}: unexpected binary file")
print("\n".join(problems) or f"OK, {count} files checked")
sys.exit(bool(problems))
