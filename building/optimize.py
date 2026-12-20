import argparse
import fnmatch
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ElementTree
from concurrent.futures import ProcessPoolExecutor

try:
    from PIL import Image
except ImportError:
    Image = None

try:
    import oxipng
except ImportError:
    oxipng = None

try:
    import imagequant
except ImportError:
    imagequant = None

SKIP_DIRS = {".git", ".haxelib", "export", "node_modules"}
JUNK_FILES = {".ds_store", "thumbs.db", "desktop.ini"}
JUNK_EXTENSIONS = {".psd", ".fla", ".xfl", ".ase", ".aseprite", ".kra", ".xcf", ".sai", ".blend", ".blend1", ".flp", ".mmpz", ".bak", ".tmp", ".orig"}
DEFAULT_KEEP = ["*lut*", "*mask*", "*gradient*", "*palette*", "*noise*", "*dither*"]
KINDS = ("png", "jpg", "json", "xml", "shader", "ogg", "video", "junk")
MEDIA_KINDS = {"ogg", "video"}

PNGQUANT = shutil.which("pngquant")
JPEGTRAN = shutil.which("jpegtran")
FFMPEG = shutil.which("ffmpeg")
FFPROBE = shutil.which("ffprobe")


def file_hash(path):
    digest = hashlib.sha1()
    with open(path, "rb") as file:
        for chunk in iter(lambda: file.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def format_size(size):
    for unit in ["B", "KB", "MB", "GB"]:
        if abs(size) < 1024 or unit == "GB":
            return f"{size:.1f} {unit}" if unit != "B" else f"{size} B"
        size /= 1024


def read(path):
    with open(path, "rb") as file:
        return file.read()


def run(command, data=None):
    result = subprocess.run(command, input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    return result.returncode, result.stdout


def kept(path, keep):
    name = path.replace("\\", "/").lower()
    return any(fnmatch.fnmatch(name, pattern) or fnmatch.fnmatch(os.path.basename(name), pattern) for pattern in keep)


def visible_pixels(image):
    rgba = image.convert("RGBA")
    return rgba.getchannel("A").tobytes() + rgba.convert("RGBa").tobytes()


def encode_png(image):
    buffer = io.BytesIO()
    params = {"compress_level": 1}
    if image.mode == "P" and "transparency" in image.info:
        params["transparency"] = image.info["transparency"]
    image.save(buffer, "PNG", **params)
    return buffer.getvalue()


def oxipng_pass(data, options):
    if oxipng is None:
        return data
    params = {"level": options["level"], "strip": oxipng.StripChunks.safe(), "optimize_alpha": True}
    if options["zopfli"]:
        params["deflate"] = oxipng.Deflaters.zopfli(15)
    try:
        return oxipng.optimize_from_memory(data, **params)
    except Exception:
        return data


def quality_range(text):
    low, _, high = text.partition("-")
    low = int(low or 0)
    return low, int(high or 100)


def pngquant_pass(source, data, options):
    low, high = quality_range(options["png_quality"])
    if imagequant is not None:
        try:
            quantized = imagequant.quantize_pil_image(source.convert("RGBA"), dithering_level=1.0, max_colors=256, min_quality=low, max_quality=high)
            return encode_png(quantized)
        except RuntimeError:
            return None
    if PNGQUANT is None:
        return None
    code, output = run([PNGQUANT, "--quality", f"{low}-{high}", "--speed", "1", "--strip", "--skip-if-larger", "-"], data)
    if code != 0 or not output:
        return None
    return output


def optimize_png(path, options):
    original = read(path)
    with Image.open(io.BytesIO(original)) as source:
        source.load()
        if options["lossy"] and not kept(path, options["keep"]):
            quantized = pngquant_pass(source, original, options)
            if quantized is not None:
                quantized = oxipng_pass(quantized, options)
                if len(quantized) < len(original) * options["min_gain"]:
                    return original, quantized
        reference = visible_pixels(source)
    data = oxipng_pass(original, options)
    if len(data) >= len(original):
        return original, original
    with Image.open(io.BytesIO(data)) as check:
        check.load()
        if visible_pixels(check) != reference:
            return original, original
    return original, data


def optimize_jpg(path, options):
    original = read(path)
    best = original
    if JPEGTRAN is not None:
        code, output = run([JPEGTRAN, "-copy", "none", "-optimize", "-progressive"], original)
        if code == 0 and output and len(output) < len(best):
            best = output
    if options["lossy"] and Image is not None and not kept(path, options["keep"]):
        with Image.open(io.BytesIO(original)) as source:
            source.load()
            image = source.convert("RGB") if source.mode not in ("RGB", "L") else source
            buffer = io.BytesIO()
            image.save(buffer, "JPEG", quality=options["jpg_quality"], optimize=True, progressive=True, subsampling="4:2:0")
            data = buffer.getvalue()
            if JPEGTRAN is not None:
                code, output = run([JPEGTRAN, "-copy", "none", "-optimize", "-progressive"], data)
                if code == 0 and output and len(output) < len(data):
                    data = output
            if len(data) < len(best) * options["min_gain"]:
                best = data
    return original, best


def optimize_json(path, options):
    original = read(path)
    try:
        data = json.loads(original.decode("utf-8-sig"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return original, original
    minified = json.dumps(data, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    return original, minified


def strip_layout_whitespace(element):
    children = list(element)
    if not children:
        return
    if element.text is not None and not element.text.strip():
        element.text = None
    for child in children:
        if child.tail is not None and not child.tail.strip():
            child.tail = None
        strip_layout_whitespace(child)


def optimize_xml(path, options):
    original = read(path)
    if b"xmlns" in original or b"<!DOCTYPE" in original or b"<![CDATA[" in original:
        return original, original
    try:
        root = ElementTree.fromstring(original)
    except ElementTree.ParseError:
        return original, original
    if root.tag == "TextureAtlas":
        for element in root.iter():
            element.text = None
            element.tail = None
    else:
        strip_layout_whitespace(root)
    declaration = b'<?xml version="1.0" encoding="utf-8"?>' if original.lstrip().startswith(b"<?xml") else b""
    minified = declaration + ElementTree.tostring(root, encoding="utf-8", xml_declaration=False)
    try:
        ElementTree.fromstring(minified)
    except ElementTree.ParseError:
        return original, original
    return original, minified


SHADER_TOKENS = re.compile(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\])*"', re.S)


def optimize_shader(path, options):
    original = read(path)
    try:
        text = original.decode("utf-8-sig")
    except UnicodeDecodeError:
        return original, original
    stripped = SHADER_TOKENS.sub(lambda match: match.group(0) if match.group(0).startswith('"') else (" " if match.group(0).startswith("/*") else ""), text)
    lines = []
    for line in stripped.splitlines():
        line = line.strip()
        if line:
            lines.append(line)
    result = ("\n".join(lines) + "\n").encode("utf-8")
    return original, result


def probe(path):
    if FFPROBE is None:
        return {}
    code, output = run([FFPROBE, "-v", "error", "-show_entries", "format=bit_rate:stream=codec_type,codec_name,bit_rate,height,width", "-of", "json", path])
    if code != 0:
        return {}
    try:
        return json.loads(output.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return {}


def stream_bitrate(info, kind):
    for stream in info.get("streams", []):
        if stream.get("codec_type") == kind and stream.get("bit_rate"):
            return int(stream["bit_rate"])
    if info.get("format", {}).get("bit_rate"):
        return int(info["format"]["bit_rate"])
    return 0


def encode_media(path, command_for):
    extension = os.path.splitext(path)[1]
    handle, temp = tempfile.mkstemp(suffix=extension)
    os.close(handle)
    try:
        code, _ = run([FFMPEG, "-v", "error", "-nostdin", "-y", "-i", path] + command_for(temp))
        if code != 0 or not os.path.isfile(temp) or os.path.getsize(temp) == 0:
            return None
        return read(temp)
    finally:
        if os.path.exists(temp):
            os.remove(temp)


def optimize_ogg(path, options):
    original = read(path)
    if FFMPEG is None or not options["lossy"] or kept(path, options["keep"]):
        return original, original
    info = probe(path)
    bitrate = stream_bitrate(info, "audio")
    if bitrate and bitrate <= options["ogg_skip_bitrate"]:
        return original, original
    data = encode_media(path, lambda out: ["-map", "0:a:0", "-c:a", "libvorbis", "-q:a", str(options["ogg_quality"]), "-map_metadata", "-1", out])
    if data is None or len(data) >= len(original) * options["min_gain"]:
        return original, original
    return original, data


def optimize_video(path, options):
    original = read(path)
    if FFMPEG is None or not options["lossy"] or kept(path, options["keep"]):
        return original, original
    height = options["video_height"]
    container = []
    if path.lower().endswith(".mp4"):
        container = ["-movflags", "+faststart"]

    def command(out):
        return [
            "-map", "0:v:0", "-map", "0:a?",
            "-c:v", "libx264", "-preset", options["video_preset"], "-crf", str(options["video_crf"]),
            "-pix_fmt", "yuv420p", "-profile:v", "high",
            "-vf", f"scale=-2:'min({height},ih)':flags=lanczos",
            "-c:a", "aac", "-b:a", options["video_audio_bitrate"],
            "-map_metadata", "-1",
        ] + container + [out]

    data = encode_media(path, command)
    if data is None or len(data) >= len(original) * options["min_gain"]:
        return original, original
    return original, data


HANDLERS = {
    "png": optimize_png,
    "jpg": optimize_jpg,
    "json": optimize_json,
    "xml": optimize_xml,
    "shader": optimize_shader,
    "ogg": optimize_ogg,
    "video": optimize_video,
}


def process(task):
    path, kind, options = task
    try:
        if kind == "junk":
            size = os.path.getsize(path)
            if not options["dry_run"]:
                os.remove(path)
            return path, kind, size, 0, None
        original, optimized = HANDLERS[kind](path, options)
    except Exception as error:
        return path, kind, 0, 0, str(error)
    if len(optimized) >= len(original):
        return path, kind, len(original), len(original), None
    if not options["dry_run"]:
        temp = path + ".tmp"
        with open(temp, "wb") as file:
            file.write(optimized)
        os.replace(temp, path)
    return path, kind, len(original), len(optimized), None


def collect(roots):
    for root in roots:
        if os.path.isfile(root):
            yield root
            continue
        for folder, dirs, files in os.walk(root):
            dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
            for name in files:
                yield os.path.join(folder, name)


def kind_of(path, kinds):
    name = os.path.basename(path).lower()
    extension = os.path.splitext(name)[1]
    if "junk" in kinds and (name in JUNK_FILES or extension in JUNK_EXTENSIONS):
        return "junk"
    mapping = {
        ".png": "png",
        ".jpg": "jpg",
        ".jpeg": "jpg",
        ".json": "json",
        ".xml": "xml",
        ".frag": "shader",
        ".vert": "shader",
        ".glsl": "shader",
        ".ogg": "ogg",
        ".mp4": "video",
        ".mkv": "video",
        ".mov": "video",
        ".webm": None,
    }
    kind = mapping.get(extension)
    return kind if kind in kinds else None


def main():
    parser = argparse.ArgumentParser(description="Optimize game assets: PNG, JPG, JSON, XML, shaders, OGG audio and videos.")
    parser.add_argument("paths", nargs="*", default=["assets", "mods"], help="Files or folders to optimize")
    for kind in KINDS:
        parser.add_argument(f"--no-{kind}", action="store_true", help=f"Skip {kind} files")
    parser.add_argument("--lossy", action="store_true", help="Allow visually lossless re-encoding of PNG, JPG, OGG and video files")
    parser.add_argument("--keep", action="append", default=[], help="Glob of files that must never be re-encoded lossily (repeatable)")
    parser.add_argument("--no-default-keep", action="store_true", help="Do not protect masks, LUTs, gradients and palettes from lossy encoding")
    parser.add_argument("--level", type=int, default=4, choices=range(0, 7), help="oxipng optimization level (0-6)")
    parser.add_argument("--zopfli", action="store_true", help="Use zopfli compression for PNG files (much slower, a few percent smaller)")
    parser.add_argument("--png-quality", default="85-100", help="pngquant quality range used with --lossy")
    parser.add_argument("--jpg-quality", type=int, default=88, help="JPEG quality used with --lossy")
    parser.add_argument("--ogg-quality", type=float, default=4, help="Vorbis quality (-1 to 10) used with --lossy")
    parser.add_argument("--ogg-skip-bitrate", type=int, default=144000, help="Leave OGG files at or below this bitrate untouched")
    parser.add_argument("--video-crf", type=int, default=26, help="x264 CRF used for videos with --lossy")
    parser.add_argument("--video-preset", default="medium", help="x264 preset used for videos with --lossy")
    parser.add_argument("--video-height", type=int, default=720, help="Maximum video height with --lossy")
    parser.add_argument("--video-audio-bitrate", default="128k", help="AAC bitrate of re-encoded videos")
    parser.add_argument("--min-gain", type=float, default=5, help="Minimum percent a lossy result must save to be kept")
    parser.add_argument("--cache", help="File that remembers already optimized files so later runs skip them")
    parser.add_argument("--duplicates", action="store_true", help="List files with identical contents")
    parser.add_argument("--dry-run", action="store_true", help="Report the savings without writing any file")
    parser.add_argument("--jobs", type=int, default=os.cpu_count() or 1, help="Number of parallel workers")
    parser.add_argument("--video-jobs", type=int, default=max(1, (os.cpu_count() or 1) // 4), help="Number of videos encoded at the same time")
    parser.add_argument("--verbose", action="store_true", help="List every optimized file")
    args = parser.parse_args()

    kinds = {kind for kind in KINDS if not getattr(args, f"no_{kind}")}
    if Image is None:
        kinds.discard("png")
        print("Pillow is not installed, skipping PNG files (pip install Pillow)", file=sys.stderr)
    if "png" in kinds and oxipng is None:
        print("pyoxipng is not installed, using Pillow only for PNG files (pip install pyoxipng)", file=sys.stderr)
    if "jpg" in kinds and JPEGTRAN is None:
        print("jpegtran is not installed, lossless JPG optimization is disabled", file=sys.stderr)
    if args.lossy:
        if imagequant is None and PNGQUANT is None:
            print("imagequant is not installed, lossy PNG quantization is disabled (pip install imagequant)", file=sys.stderr)
        if FFMPEG is None or FFPROBE is None:
            print("ffmpeg is not installed, OGG and video re-encoding are disabled", file=sys.stderr)
    else:
        kinds.discard("ogg")
        kinds.discard("video")

    options = {
        "lossy": args.lossy,
        "keep": [pattern.lower() for pattern in args.keep + ([] if args.no_default_keep else DEFAULT_KEEP)],
        "level": args.level,
        "zopfli": args.zopfli,
        "png_quality": args.png_quality,
        "jpg_quality": args.jpg_quality,
        "ogg_quality": args.ogg_quality,
        "ogg_skip_bitrate": args.ogg_skip_bitrate,
        "video_crf": args.video_crf,
        "video_preset": args.video_preset,
        "video_height": args.video_height,
        "video_audio_bitrate": args.video_audio_bitrate,
        "min_gain": max(0.0, 1.0 - args.min_gain / 100.0),
        "dry_run": args.dry_run,
    }

    cache = {}
    if args.cache and os.path.isfile(args.cache):
        try:
            with open(args.cache, "r", encoding="utf-8") as file:
                cache = json.load(file)
        except (OSError, json.JSONDecodeError):
            cache = {}

    roots = [path for path in args.paths if os.path.exists(path)]
    if not roots:
        print("Nothing to optimize")
        return 0

    tasks = []
    video_tasks = []
    hashes = {}
    skipped = 0
    for path in collect(roots):
        kind = kind_of(path, kinds)
        if args.duplicates and kind != "junk":
            hashes.setdefault(file_hash(path), []).append(path)
        if kind is None:
            continue
        if kind != "junk" and cache.get(os.path.abspath(path)) == file_hash(path):
            skipped += 1
            continue
        (video_tasks if kind == "video" else tasks).append((path, kind, options))

    tasks.sort(key=lambda task: -os.path.getsize(task[0]) if os.path.exists(task[0]) else 0)

    totals = {kind: [0, 0, 0] for kind in KINDS}
    errors = 0

    def consume(results):
        nonlocal errors
        for path, kind, before, after, error in results:
            if error is not None:
                errors += 1
                print(f"Failed to optimize {path}: {error}", file=sys.stderr)
                continue
            totals[kind][0] += before
            totals[kind][1] += after
            if args.cache and not args.dry_run and kind != "junk":
                cache[os.path.abspath(path)] = file_hash(path)
            if after < before:
                totals[kind][2] += 1
                if args.verbose:
                    print(f"{path}: {format_size(before)} -> {format_size(after)}", flush=True)

    with ProcessPoolExecutor(max_workers=max(1, args.jobs)) as executor:
        consume(executor.map(process, tasks, chunksize=4))
    if video_tasks:
        with ProcessPoolExecutor(max_workers=max(1, args.video_jobs)) as executor:
            consume(executor.map(process, video_tasks, chunksize=1))

    saved_total = 0
    before_total = 0
    for kind, (before, after, count) in totals.items():
        if before == 0:
            continue
        saved = before - after
        saved_total += saved
        before_total += before
        percent = saved * 100 / before if before else 0
        print(f"{kind.upper()}: {count} files optimized, {format_size(before)} -> {format_size(after)} (saved {format_size(saved)}, {percent:.1f}%)")
    if skipped:
        print(f"Skipped {skipped} files already optimized")
    if args.duplicates:
        for paths in hashes.values():
            if len(paths) > 1:
                print("Duplicates: " + ", ".join(sorted(paths)))
    if args.cache and not args.dry_run:
        with open(args.cache, "w", encoding="utf-8") as file:
            json.dump(cache, file)
    action = "Would save" if args.dry_run else "Saved"
    percent = saved_total * 100 / before_total if before_total else 0
    print(f"{action} {format_size(saved_total)} in total ({percent:.1f}%)")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
