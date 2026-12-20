import argparse
import hashlib
import io
import json
import os
import sys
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

SKIP_DIRS = {".git", ".haxelib", "export", "node_modules"}
JUNK_FILES = {".ds_store", "thumbs.db", "desktop.ini"}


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


def pixels_of(image):
    return image.convert("RGBA").tobytes()


def to_palette(image):
    rgba = image.convert("RGBA")
    colors = rgba.getcolors(256)
    if colors is None:
        return None
    palette = [color for _, color in colors]
    index = {color: i for i, color in enumerate(palette)}
    result = Image.new("P", rgba.size)
    raw = rgba.tobytes()
    result.putdata([index[tuple(raw[i:i + 4])] for i in range(0, len(raw), 4)])
    flat = []
    for r, g, b, _ in palette:
        flat.extend((r, g, b))
    result.putpalette(flat)
    alphas = bytes(a for _, _, _, a in palette)
    if any(a != 255 for a in alphas):
        result.info["transparency"] = alphas
    return result


def encode_png(image):
    buffer = io.BytesIO()
    params = {"optimize": True}
    if image.mode == "P" and "transparency" in image.info:
        params["transparency"] = image.info["transparency"]
    image.save(buffer, "PNG", **params)
    return buffer.getvalue()


def oxipng_pass(data, level):
    if oxipng is None:
        return data
    try:
        return oxipng.optimize_from_memory(data, level=level, strip=oxipng.StripChunks.safe())
    except Exception:
        return data


def optimize_png(path, palette, level):
    with open(path, "rb") as file:
        original = file.read()
    with Image.open(io.BytesIO(original)) as source:
        source.load()
        reference = pixels_of(source)
        candidates = [source]
        if source.mode in ("RGBA", "LA") and source.getchannel("A").getextrema() == (255, 255):
            candidates.append(source.convert("RGB"))
        if palette and source.mode != "P":
            paletted = to_palette(source)
            if paletted is not None:
                candidates.append(paletted)
        best = original
        for candidate in candidates:
            try:
                data = oxipng_pass(encode_png(candidate), level)
            except (OSError, ValueError):
                continue
            if len(data) >= len(best):
                continue
            with Image.open(io.BytesIO(data)) as check:
                check.load()
                if pixels_of(check) != reference:
                    continue
            best = data
    return original, best


def optimize_json(path):
    with open(path, "rb") as file:
        original = file.read()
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


def optimize_xml(path):
    with open(path, "rb") as file:
        original = file.read()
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


def process(task):
    path, kind, palette, level, dry_run = task
    try:
        if kind == "junk":
            size = os.path.getsize(path)
            if not dry_run:
                os.remove(path)
            return path, kind, size, 0, None
        if kind == "png":
            original, optimized = optimize_png(path, palette, level)
        elif kind == "json":
            original, optimized = optimize_json(path)
        else:
            original, optimized = optimize_xml(path)
    except Exception as error:
        return path, kind, 0, 0, str(error)
    if len(optimized) >= len(original):
        return path, kind, len(original), len(original), None
    if not dry_run:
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
    if "junk" in kinds and os.path.basename(path).lower() in JUNK_FILES:
        return "junk"
    extension = os.path.splitext(path)[1].lower()
    if extension == ".png" and "png" in kinds:
        return "png"
    if extension == ".json" and "json" in kinds:
        return "json"
    if extension == ".xml" and "xml" in kinds:
        return "xml"
    return None


def main():
    parser = argparse.ArgumentParser(description="Losslessly optimize PNG, JSON and XML files and remove junk files.")
    parser.add_argument("paths", nargs="*", default=["assets", "mods"], help="Files or folders to optimize")
    parser.add_argument("--no-png", action="store_true", help="Skip PNG images")
    parser.add_argument("--no-json", action="store_true", help="Skip JSON files")
    parser.add_argument("--no-xml", action="store_true", help="Skip XML files")
    parser.add_argument("--no-junk", action="store_true", help="Keep junk files such as .DS_Store and Thumbs.db")
    parser.add_argument("--level", type=int, default=4, choices=range(0, 7), help="oxipng optimization level (0-6)")
    parser.add_argument("--cache", help="File that remembers already optimized files so later runs skip them")
    parser.add_argument("--duplicates", action="store_true", help="List files with identical contents")
    parser.add_argument("--no-palette", action="store_true", help="Do not convert images with 256 colors or less to palette PNGs")
    parser.add_argument("--dry-run", action="store_true", help="Report the savings without writing any file")
    parser.add_argument("--jobs", type=int, default=os.cpu_count() or 1, help="Number of parallel workers")
    parser.add_argument("--verbose", action="store_true", help="List every optimized file")
    args = parser.parse_args()

    kinds = set()
    if not args.no_png:
        if Image is None:
            print("Pillow is not installed, skipping PNG files (pip install Pillow)", file=sys.stderr)
        else:
            kinds.add("png")
    if not args.no_json:
        kinds.add("json")
    if not args.no_xml:
        kinds.add("xml")
    if not args.no_junk:
        kinds.add("junk")
    if "png" in kinds and oxipng is None:
        print("pyoxipng is not installed, using Pillow only for PNG files (pip install pyoxipng)", file=sys.stderr)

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
        tasks.append((path, kind, not args.no_palette, args.level, args.dry_run))

    totals = {kind: [0, 0, 0] for kind in ("png", "json", "xml", "junk")}
    errors = 0
    with ProcessPoolExecutor(max_workers=max(1, args.jobs)) as executor:
        for path, kind, before, after, error in executor.map(process, tasks, chunksize=8):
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
                    print(f"{path}: {format_size(before)} -> {format_size(after)}")

    saved_total = 0
    for kind, (before, after, count) in totals.items():
        if before == 0:
            continue
        saved = before - after
        saved_total += saved
        print(f"{kind.upper()}: {count} files optimized, {format_size(before)} -> {format_size(after)} (saved {format_size(saved)})")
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
    print(f"{action} {format_size(saved_total)} in total")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
