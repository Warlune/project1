"""Unpack one generic Chrome canvas atlas from a local CDP payload.

No challenge data are read. An absent local Futura face or failed browser run
must fail closed before artifact upload.
"""
from __future__ import annotations

import base64
import hashlib
import html
import json
import re
import struct
import sys
from pathlib import Path


def main() -> None:
    dump_path, output_dir = map(Path, sys.argv[1:3])
    source = dump_path.read_text(encoding="utf-8")
    if source.lstrip().startswith("<"):
        match = re.search(r'<pre id="payload">([^<]+)</pre>', source)
        if not match:
            raise RuntimeError("Chrome did not produce a payload element")
        encoded = html.unescape(match.group(1)).strip()
    else:
        encoded = source.strip()
    if encoded.startswith("ERROR:"):
        raise RuntimeError(encoded[:500])
    payload = json.loads(base64.b64decode(encoded, validate=True))
    manifest = payload["manifest"]
    candidate = manifest["candidates"][0]
    assert manifest["complete"] is True
    assert manifest["alphabet"] == "0123456789abcdefx"
    assert manifest["font"] == "Futura-Medium"
    assert manifest["css_font_size_px"] == 31
    assert manifest["scale"] == 2
    assert len(candidate["single_width_px"]) == 17
    assert len(candidate["pair_width_px"]) == 17 * 17
    assert 42 <= manifest["rendered_digit_zero_path_height_px"] <= 54
    assert manifest["geometry"]["width_px"] == 3168
    assert manifest["geometry"]["height_px"] == 640
    png = base64.b64decode(payload["png_base64"], validate=True)
    assert len(png) < 10 * 1024 * 1024
    assert png[:8] == b"\x89PNG\r\n\x1a\n"
    assert struct.unpack(">II", png[16:24]) == (3168, 640)
    digest = hashlib.sha256(png).hexdigest()
    candidate["sha256"] = digest
    manifest["png_sha256"] = digest
    output_dir.mkdir(parents=True, exist_ok=True)
    (output_dir / candidate["file"]).write_bytes(png)
    manifest_bytes = (json.dumps(manifest, indent=2, sort_keys=True) + "\n").encode()
    (output_dir / "manifest.json").write_bytes(manifest_bytes)
    (output_dir / "SHA256SUMS.txt").write_text(
        f"{digest}  {candidate['file']}\n"
        f"{hashlib.sha256(manifest_bytes).hexdigest()}  manifest.json\n",
        encoding="utf-8",
    )
    print("Generic browser atlas:", digest,
          "zero height:", manifest["rendered_digit_zero_path_height_px"])


if __name__ == "__main__":
    main()

