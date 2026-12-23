#!/usr/bin/env python3
import base64
import io
import os
from pathlib import Path
import stat
import sys
import zipfile


def extract(data, target_dir):
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        for entry in archive.infolist():
            if entry.is_dir():
                continue
            if stat.S_ISLNK(entry.external_attr >> 16) or entry.file_size > 5_000_000:
                raise ValueError('Invalid profile zip entry')
            path = Path(entry.filename)
            if path.is_absolute() or '..' in path.parts or path.suffix != '.mobileprovision':
                raise ValueError('Profile zip may contain only .mobileprovision files')
            target = target_dir / path.name
            if target.exists():
                raise ValueError('Duplicate profile filename')
            target.write_bytes(archive.read(entry))


def main(root, *zip_variables):
    root = Path(root)
    (root / 'profiles').mkdir(parents=True, exist_ok=True)
    (root / 'certificate.p12').write_bytes(
        base64.b64decode(os.environ['IOS_CERTIFICATE_P12_BASE64'], validate=True))
    for variable in zip_variables:
        extract(base64.b64decode(os.environ[variable], validate=True), root / 'profiles')


if __name__ == '__main__':
    main(*sys.argv[1:])
