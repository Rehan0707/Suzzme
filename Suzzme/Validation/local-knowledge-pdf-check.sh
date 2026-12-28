#!/bin/zsh
set -eu
cd "${0:A:h}/.."
knowledge_pdf_output=$(mktemp -d)
trap 'rm -rf "$knowledge_pdf_output"' EXIT

# Reuse the established standalone validation source boundary without adding an app test target.
python3 - "$PWD" "$knowledge_pdf_output" <<'PY'
import pathlib
import re
import sys

root, output = map(pathlib.Path, sys.argv[1:])
tests = output / 'Tests'
tests.mkdir()
script = (root / 'Validation/local-knowledge-check.sh').read_text()
sources = re.findall(r'^  (.+\.swift)(?: \\| -o)', script, re.MULTILINE)
sources = [source for source in sources if not source.endswith('/LocalKnowledgeChecks.swift')]
sources.append('Validation/LocalKnowledgePDFTests.swift')
for source in sources:
    (tests / pathlib.Path(source).name).symlink_to(root / source)
(output / 'Package.swift').write_text('''// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "KnowledgeValidation", platforms: [.macOS(.v26)],
    targets: [.testTarget(name: "KnowledgeTests", path: "Tests")])
''')
PY

CLANG_MODULE_CACHE_PATH="$knowledge_pdf_output/ModuleCache" \
SWIFTPM_MODULECACHE_OVERRIDE="$knowledge_pdf_output/ModuleCache" \
swift test --package-path "$knowledge_pdf_output" --cache-path "$knowledge_pdf_output/Cache" \
  --config-path "$knowledge_pdf_output/Config" --security-path "$knowledge_pdf_output/Security" \
  --disable-sandbox --jobs 2
