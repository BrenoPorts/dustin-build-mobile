import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile

ENGINE_SHADER = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "source", "funkin", "backend", "shaders", "FunkinShader.hx")


def read_templates():
    with open(ENGINE_SHADER, "r", encoding="utf-8") as file:
        source = file.read()
    templates = {}
    for name in ("fragHeader", "fragBody", "vertHeader", "vertBody"):
        match = re.search(r'public static final ' + name + r':String = "(.*?)";', source, re.S)
        if match is None:
            raise SystemExit(f"Could not find ShaderTemplates.{name} in {ENGINE_SHADER}")
        templates[name] = match.group(1)
    return templates


def build(source, kind, templates):
    header = templates["fragHeader"] if kind == "frag" else templates["vertHeader"]
    body = templates["fragBody"] if kind == "frag" else templates["vertBody"]
    source = source.replace("#pragma header", header).replace("#pragma body", body)
    prefix = "#version 100\n"
    if kind == "frag" and any(token in source for token in ("fwidth", "dFdx", "dFdy")):
        prefix += "#extension GL_OES_standard_derivatives : enable\n"
    prefix += "#ifdef GL_ES\nprecision highp float;\n#endif\n"
    return prefix + source


def collect(roots):
    for root in roots:
        if os.path.isfile(root):
            yield root
            continue
        for folder, dirs, files in os.walk(root):
            dirs[:] = [d for d in dirs if d not in (".git", "export", ".haxelib")]
            for name in sorted(files):
                if name.endswith((".frag", ".vert")):
                    yield os.path.join(folder, name)


def main():
    parser = argparse.ArgumentParser(description="Validate game shaders as GLSL ES 1.00, the way they are compiled on Android and iOS.")
    parser.add_argument("paths", nargs="*", default=["assets", "mods"])
    parser.add_argument("--validator", default=shutil.which("glslangValidator") or shutil.which("glslang"))
    parser.add_argument("--strict", action="store_true", help="Exit with an error when a shader fails")
    args = parser.parse_args()

    if not args.validator:
        print("glslangValidator was not found", file=sys.stderr)
        return 1

    templates = read_templates()
    failures = []
    checked = 0
    with tempfile.TemporaryDirectory() as temp:
        for path in collect(args.paths):
            kind = "frag" if path.endswith(".frag") else "vert"
            with open(path, "r", encoding="utf-8", errors="replace") as file:
                source = file.read()
            target = os.path.join(temp, "shader." + kind)
            with open(target, "w", encoding="utf-8") as file:
                file.write(build(source, kind, templates))
            result = subprocess.run([args.validator, "-S", kind, target], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            checked += 1
            if result.returncode != 0:
                errors = [line for line in result.stdout.splitlines() if "ERROR" in line and "compilation errors" not in line]
                failures.append((path, errors))

    for path, errors in failures:
        print(f"FAILED {path}")
        for error in errors:
            print(f"    {error}")
    print(f"Checked {checked} shaders, {len(failures)} failed")
    return 1 if failures and args.strict else 0


if __name__ == "__main__":
    sys.exit(main())
