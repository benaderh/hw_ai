#!/usr/bin/env python3
"""
Optimizes C:\\Users\\M\\Documents\\GitHub\\QuranHW into modular offline packs
ready to upload to GitHub Releases (`packs-v1`) or push via ADB.

Usage:
  python tools/prepare_quranhw_packs.py ^
    --src "C:\\Users\\M\\Documents\\GitHub\\QuranHW" ^
    --out "C:\\Users\\M\\Documents\\GitHub\\QuranHW_packs"

Optional Opus audio re-encoding (requires ffmpeg in PATH):
  python tools/prepare_quranhw_packs.py --audio-codec opus --only-audio
"""

import argparse
import hashlib
import io
import json
import os
import shutil
import subprocess
import tempfile
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from PIL import Image


def convert_page_to_webp(src_path: Path, max_width: int, quality: int) -> tuple[str, bytes]:
    with Image.open(src_path) as im:
        if im.mode not in ("RGB", "RGBA"):
            im = im.convert("RGB")
        if max_width > 0 and im.width > max_width:
            new_height = int(round(im.height * (max_width / im.width)))
            im = im.resize((max_width, new_height), Image.Resampling.LANCZOS)
        buf = io.BytesIO()
        im.save(buf, format="WEBP", quality=quality, method=6)
        return f"{src_path.stem}.webp", buf.getvalue()


def build_webp_pack(src_dir: Path, subdir: str, out_zip: Path, max_width: int, quality: int) -> dict:
    files = sorted(
        [p for p in src_dir.iterdir() if p.is_file() and p.suffix.lower() in (".jpg", ".jpeg", ".png", ".webp")],
        key=lambda p: p.name,
    )
    raw_bytes = sum(p.stat().st_size for p in files)

    def _task(p: Path):
        return convert_page_to_webp(p, max_width=max_width, quality=quality)

    with ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as pool:
        results = list(pool.map(_task, files))

    with zipfile.ZipFile(out_zip, "w", compression=zipfile.ZIP_STORED) as zf:
        for name, data in results:
            zf.writestr(f"{subdir}/{name}", data)

    return finalize_pack_stats(out_zip, len(results), raw_bytes)


def transcode_to_opus(src_path: Path, tmp_dir: Path, kbps: int) -> Path:
    out_path = tmp_dir / f"{src_path.stem}.ogg"
    cmd = [
        "ffmpeg",
        "-y",
        "-loglevel",
        "error",
        "-i",
        str(src_path),
        "-c:a",
        "libopus",
        "-application",
        "voip",
        "-vbr",
        "on",
        "-ac",
        "1",
        "-b:a",
        f"{kbps}k",
        str(out_path),
    ]
    subprocess.run(cmd, check=True)
    return out_path


def build_audio_pack(src_dir: Path, subdir: str, out_zip: Path, codec: str, kbps: int) -> dict:
    files = sorted(
        [p for p in src_dir.iterdir() if p.is_file() and p.suffix.lower() != ".xls"],
        key=lambda p: p.name,
    )
    raw_bytes = sum(p.stat().st_size for p in files)

    if codec == "opus":
        if not shutil.which("ffmpeg"):
            raise RuntimeError("ffmpeg is required for --audio-codec opus")
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            with ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as pool:
                out_files = list(pool.map(lambda f: transcode_to_opus(f, tmp_dir, kbps), files))
            with zipfile.ZipFile(out_zip, "w", compression=zipfile.ZIP_STORED) as zf:
                for f in sorted(out_files, key=lambda p: p.name):
                    zf.write(f, arcname=f"{subdir}/{f.name}")
            return finalize_pack_stats(out_zip, len(out_files), raw_bytes)

    return build_zip_from_groups([(subdir, files)], out_zip, compress_level=0)


def build_zip_from_groups(groups: list[tuple[str, list[Path]]], out_zip: Path, compress_level: int) -> dict:
    raw_bytes = 0
    count = 0
    compression = zipfile.ZIP_DEFLATED if compress_level > 0 else zipfile.ZIP_STORED
    kwargs = {"compresslevel": compress_level} if compress_level > 0 else {}

    with zipfile.ZipFile(out_zip, "w", compression=compression, **kwargs) as zf:
        for subdir, files in groups:
            for f in sorted(files, key=lambda p: p.name):
                raw_bytes += f.stat().st_size
                count += 1
                zf.write(f, arcname=f"{subdir}/{f.name}")

    return finalize_pack_stats(out_zip, count, raw_bytes)


def finalize_pack_stats(zip_path: Path, count: int, raw_bytes: int) -> dict:
    h = hashlib.sha256()
    with open(zip_path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    size_bytes = zip_path.stat().st_size
    return {
        "file": zip_path.name,
        "count": count,
        "raw_mb": round(raw_bytes / 1048576, 2),
        "pack_mb": round(size_bytes / 1048576, 2),
        "sha256": h.hexdigest(),
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--src", default=r"C:\Users\M\Documents\GitHub\QuranHW")
    parser.add_argument("--out", default=r"C:\Users\M\Documents\GitHub\QuranHW_packs")
    parser.add_argument("--hi-quality", type=int, default=75)
    parser.add_argument("--wi-quality", type=int, default=72)
    parser.add_argument("--wi-max-width", type=int, default=900)
    parser.add_argument("--audio-codec", choices=["copy", "opus"], default="copy")
    parser.add_argument("--ha-kbps", type=int, default=10)
    parser.add_argument("--wa-kbps", type=int, default=8)
    parser.add_argument("--only-audio", action="store_true")
    args = parser.parse_args()

    src_root = Path(args.src)
    out_root = Path(args.out)
    out_root.mkdir(parents=True, exist_ok=True)

    manifest_path = out_root / "manifest.json"
    existing = {}
    if args.only_audio and manifest_path.exists():
        for entry in json.loads(manifest_path.read_text(encoding="utf-8")):
            existing[entry["file"]] = entry

    if not args.only_audio:
        print("1/6 Building pack_xls.zip ...", flush=True)
        ha_xls = list((src_root / "HA").glob("*.xls"))
        wa_xls = list((src_root / "WA").glob("*.xls"))
        existing["pack_xls.zip"] = build_zip_from_groups([("HA", ha_xls), ("WA", wa_xls)], out_root / "pack_xls.zip", 9)

        print("2/6 Building pack_fonts.zip ...", flush=True)
        font_dir = src_root / "font"
        if not font_dir.exists():
            font_dir = src_root / "fonts"
        fonts = [p for p in font_dir.iterdir() if p.is_file() and p.suffix.lower() in (".otf", ".ttf")]
        existing["pack_fonts.zip"] = build_zip_from_groups([("font", fonts)], out_root / "pack_fonts.zip", 9)

        print("3/6 Building pack_hi.zip (WebP) ...", flush=True)
        existing["pack_hi.zip"] = build_webp_pack(src_root / "HI", "HI", out_root / "pack_hi.zip", max_width=0, quality=args.hi_quality)

        print("4/6 Building pack_wi.zip (WebP resized) ...", flush=True)
        existing["pack_wi.zip"] = build_webp_pack(src_root / "WI", "WI", out_root / "pack_wi.zip", max_width=args.wi_max_width, quality=args.wi_quality)

    print(f"5/6 Building pack_ha_audio.zip ({args.audio_codec}) ...", flush=True)
    existing["pack_ha_audio.zip"] = build_audio_pack(src_root / "HA", "HA", out_root / "pack_ha_audio.zip", args.audio_codec, args.ha_kbps)

    print(f"6/6 Building pack_wa_audio.zip ({args.audio_codec}) ...", flush=True)
    existing["pack_wa_audio.zip"] = build_audio_pack(src_root / "WA", "WA", out_root / "pack_wa_audio.zip", args.audio_codec, args.wa_kbps)

    order = [
        "pack_xls.zip",
        "pack_fonts.zip",
        "pack_hi.zip",
        "pack_wi.zip",
        "pack_ha_audio.zip",
        "pack_wa_audio.zip",
    ]
    manifest = [existing[k] for k in order if k in existing]
    manifest_path.write_text(json.dumps(manifest, indent=2), encoding="utf-8")

    total_raw = sum(m["raw_mb"] for m in manifest)
    total_pack = sum(m["pack_mb"] for m in manifest)
    print("\n=== Summary ===")
    for m in manifest:
        print(f"  {m['file']:18s} | {m['count']:4d} files | {m['raw_mb']:6.2f} MB -> {m['pack_mb']:6.2f} MB")
    print(f"  TOTAL (without ONNX): {total_raw:.2f} MB -> {total_pack:.2f} MB")
    print(f"  Manifest written to: {manifest_path}")


if __name__ == "__main__":
    main()
