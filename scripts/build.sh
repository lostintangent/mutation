#!/bin/bash
# Build Mutation, or the same app with the benchmark scripts/bench.sh plays, and wrap it in Mutation.app in
# .build/app or .build/benchmark. Bundle holds the rest of the app: its Info.plist adds to the bundle's, Resources
# joins the bundle's, the server's launchd plist goes where the app registers it as a login item, Mutation.icon becomes
# its icon, and Mutation.entitlements signs it under the hardened runtime, as notarization requires. A release names
# its Developer ID in CODESIGN_IDENTITY and its version in MUTATION_VERSION, and any other build takes the version of
# the latest release it holds.
set -euo pipefail
cd "$(dirname "$0")/.."
usage="Usage: scripts/build.sh app|benchmark"
case "${1:-}" in
    # The executable is also the app's server and each shell's supervisor, so Activity Monitor shows them as Mutation.
    app) kind=app; product=Main ;;
    # Mutation.app ships none of the benchmark.
    benchmark) kind=benchmark; product=MutationBench ;;
    *) echo "$usage" >&2; exit 2 ;;
esac
minimum=27.0
triple="$(uname -m)-apple-macosx$minimum"

build=(xcrun swift build -c release --triple "$triple" --product "$product")
"${build[@]}"
bin=$("${build[@]}" --show-bin-path)

# Mutation sees Thrush only through its products, as any app does. The Release build rejects @testable. This rejects
# @_spi, an import of a module no product holds, and a file linked in from outside.
thrush=$(swift package show-dependencies --format json |
    jq -r '.dependencies[] | select(.identity == "thrush") | .path')
targets=$(swift package dump-package --package-path "$thrush")
modules=$(jq -r '[.targets[].name] | join("|")' <<< "$targets")
hidden=$(jq -r '[.products[].targets[]] as $public | [.targets[].name | select(IN($public[]) | not)] | join("|")' \
    <<< "$targets")
import="^[[:space:]]*(@[^[:space:]]+[[:space:]]+)*([a-z]+[[:space:]]+)?import[[:space:]]+([a-z]+[[:space:]]+)?"
end="([.;[:space:]]|$)"
if grep -rnE --include='*.swift' -e "$import($hidden)$end" -e "@(testable|_spi).*import.*($modules)$end" \
        Sources Benchmarks Tests || find Sources Benchmarks Tests Bundle -type l -print | grep .; then
    echo "Mutation reaches Thrush other than through its products." >&2
    exit 1
fi

out="$PWD/.build/$kind"
mkdir -p "$out"
stage=$(mktemp -d "$out/package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Mutation.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Library/LaunchAgents"
cp "$bin/$product" "$app/Contents/MacOS/Mutation"
cp -R Bundle/Resources/. "$app/Contents/Resources/"
# Each shell has the app's executable as the `mutation` command and as the stand-in for each of the tools,
# tern, toy and toy-box, from this folder on its PATH.
mkdir "$app/Contents/Resources/bin"
for command in mutation tern toy toy-box; do ln -s ../../MacOS/Mutation "$app/Contents/Resources/bin/$command"; done
cp Bundle/dev.thrush.mutation.server.plist "$app/Contents/Library/LaunchAgents/"
# actool turns the layered icon into Assets.car, which draws it in each of macOS's icon styles, and an .icns for
# older readers. It finds a layered icon only by its absolute path.
xcrun actool "$PWD/Bundle/Mutation.icon" --compile "$app/Contents/Resources" --platform macosx \
    --minimum-deployment-target "$minimum" --target-device mac --app-icon Mutation \
    --output-partial-info-plist "$stage/icon.plist" >/dev/null

commit=$(git rev-parse HEAD 2>/dev/null || echo unknown)
dirty=false
if [[ -n "$(git status --porcelain 2>/dev/null)" ]]; then dirty=true; fi
toolchain=$(xcrun swift --version | head -1)
sdk=$(xcrun --sdk macosx --show-sdk-version)
version=${MUTATION_VERSION:-$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || echo v0.1)}
python3 - "$app/Contents/Info.plist" "$stage/icon.plist" "$commit" "$dirty" "$toolchain" "$sdk" "$minimum" \
    "${version#v}" <<'PY'
import plistlib
import sys
from pathlib import Path
path, icon, commit, dirty, toolchain, sdk, minimum, version = sys.argv[1:]
info = dict(CFBundleDevelopmentRegion="en", CFBundleExecutable="Mutation", CFBundleName="Mutation",
            CFBundleDisplayName="Mutation", CFBundlePackageType="APPL", CFBundleShortVersionString=version,
            CFBundleVersion=version, CFBundleInfoDictionaryVersion="6.0", LSMinimumSystemVersion=minimum,
            NSHighResolutionCapable=True, NSPrincipalClass="NSApplication", CFBundleSupportedPlatforms=["MacOSX"],
            DTSDKName="macosx" + sdk, MutationGitCommit=commit, MutationWorktreeDirty=dirty == "true",
            MutationToolchain=toolchain)
info.update(plistlib.loads(Path(icon).read_bytes()))
info.update(plistlib.loads(Path("Bundle/Info.plist").read_bytes()))
with open(path, "wb") as f:
    plistlib.dump(info, f)
PY
if [[ -n "$(find "$app" \( -name '*.bundle' -o -name '*.metallib' \) -print -quit)" ]]; then
    echo "Unexpected package or shader resource in the app." >&2
    exit 1
fi
codesign --force --sign "${CODESIGN_IDENTITY:--}" --options runtime --timestamp \
    --entitlements Bundle/Mutation.entitlements "$app" >/dev/null
# Code nested in a bundle must be signed before the bundle, and the deep check fails on any left unsigned.
codesign --verify --strict --deep "$app"
# Two builds publish in turn, so neither moves its app into the other's.
lockf -k "$out/.lock" sh -c 'rm -rf "$1" && mv "$2" "$1"' sh "$out/Mutation.app" "$app"
echo "$out/Mutation.app"
