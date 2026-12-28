"""Prepare the exact llama.cpp source used by the OHOS research benchmark."""
import hashlib
import json
import urllib.request
import zipfile
from pathlib import Path

COMMIT = 'e60eff95fda7b6e46bf402a8e9f1e86d88ab29c8'
SHA256 = '131851e1a0ebbf5c3fa5ccf810fc61b3a3a05cfd9a749a95524f7b31145b9c65'


def digest(path):
    hasher = hashlib.sha256()
    with path.open('rb') as source:
        for data in iter(lambda: source.read(4 * 1024 * 1024), b''):
            hasher.update(data)
    return hasher.hexdigest()


def main():
    root = Path(__file__).resolve().parent.parent
    directory = root / 'artifacts/edge-model'
    directory.mkdir(parents=True, exist_ok=True)
    archive = directory / 'llama-source.zip'
    url = f'https://codeload.github.com/ggml-org/llama.cpp/zip/{COMMIT}'
    if not archive.exists() or digest(archive) != SHA256:
        partial = archive.with_suffix('.zip.part')
        with urllib.request.urlopen(url, timeout=60) as response, partial.open('wb') as target:
            while data := response.read(4 * 1024 * 1024):
                target.write(data)
        if digest(partial) != SHA256:
            raise ValueError('Pinned llama.cpp archive SHA-256 mismatch')
        partial.replace(archive)
    extracted = directory / 'llama-source'
    source = extracted / f'llama.cpp-{COMMIT}'
    if not (source / 'include/llama.h').exists():
        with zipfile.ZipFile(archive) as bundled:
            for entry in bundled.infolist():
                destination = (extracted / entry.filename).resolve()
                if not destination.is_relative_to(extracted.resolve()):
                    raise ValueError('Source archive path escapes target directory')
            bundled.extractall(extracted)
    manifest = {'repository': 'ggml-org/llama.cpp', 'commit': COMMIT, 'url': url,
                'sha256': SHA256, 'bytes': archive.stat().st_size, 'verified': True}
    (directory / 'llama-source-manifest.json').write_text(
        json.dumps(manifest, indent=2), encoding='utf-8')
    print(json.dumps(manifest))


if __name__ == '__main__':
    main()
