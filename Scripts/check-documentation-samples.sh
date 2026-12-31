#!/usr/bin/env bash
# Compiles the Swift samples of the README, the guides and the site, so they cannot drift from the API.
#
# The samples of a page form one program, as if a reader pasted them into a main.swift in order, so a
# sample can use what the page showed before it. A program that imports Testing becomes a test target,
# and its tests run. Two comments on a line above a sample change how it is checked:
#
#   <!-- separate example -->        The next sample starts a new program.
#   <!-- not compiled: <reason> -->  The next sample is skipped.
#
# Samples with the title Package.swift are parts of a manifest and are skipped. Linux has no Security
# framework, so the programs that import it are only compiled on macOS.
set -euo pipefail

cd "$(dirname "$0")/.."
repository="$(pwd)"
package="$repository/.build/documentation-samples"
# The sources are written again each time. The build directory stays, so a second run is fast.
rm -rf "$package/Package.swift" "$package/Sources" "$package/Tests" "$package/programs"
mkdir -p "$package/programs"

for page in README.md $(find Documentation/Site Sources -name '*.md' | sort); do
    awk -v page="$page" -v prefix="$package/programs/$(tr -c 'A-Za-z0-9\n' '_' <<< "${page%.md}")" '
        function start() { program = sprintf("%s_%d.swift", prefix, ++count) }
        BEGIN { start() }
        # A sample that the rules below would miss must not pass unnoticed.
        function fail(message) { printf "%s:%d: error: %s\n", page, NR, message > "/dev/stderr"; failed = 1; exit 1 }
        !inside && tolower($0) ~ /^[ \t]*```+[ \t]*swift/ && !/^```swift( title="[^"]*")?$/ { fail("write this fence as ```swift, without indentation") }
        !inside && skip && NF && !/^```swift( title="[^"]*")?$/ { fail("expected the sample that is not compiled") }
        /^<!-- separate example -->$/ { start(); next }
        /^<!-- not compiled: .* -->$/ { skip = 1; next }
        /^```swift( title="[^"]*")?$/ && !inside {
            inside = 1
            if ($0 ~ /title="Package\.swift"/) skip = 1
            if (!skip) printf "#sourceLocation(file: \"%s/%s\", line: %d)\n", ENVIRON["PWD"], page, NR + 1 > program
            next
        }
        /^```[ \t]*$/ && inside { inside = 0; skip = 0; next }
        inside && !skip { print > program }
        END { if (inside && !failed) fail("this sample has no closing fence") }
    ' "$page"
done

targets=()
for program in "$package"/programs/*.swift; do
    name="$(basename "$program" .swift)"
    if [ "$(uname)" = Linux ] && grep -q '^import Security$' "$program"; then
        echo "Skipped $name: the Security framework is not available on Linux."
        continue
    fi
    if grep -q '^import Testing$' "$program"; then
        kind=testTarget directory="Tests/$name" file=Samples.swift
    else
        kind=executableTarget directory="Sources/$name" file=main.swift
    fi
    mkdir -p "$package/$directory"
    cp "$program" "$package/$directory/$file"
    targets+=("        .$kind(name: \"$name\", dependencies: dependencies, swiftSettings: settings),")
done

# The same requirement as SwiftStash's own, which an app that encrypts its cache adds on Linux.
crypto="$(grep -F 'apple/swift-crypto.git' Package.swift | sed 's/^ *//; s/,$//')"

cat > "$package/Package.swift" <<MANIFEST
// swift-tools-version: 6.4
import PackageDescription

let dependencies: [Target.Dependency] = [
    .product(name: "SwiftStash", package: "swift-stash"),
    .product(name: "SwiftStashNetworkTime", package: "swift-stash"),
    .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux]))
]
let settings: [SwiftSetting] = [.treatAllWarnings(as: .error)]

let package = Package(
    name: "DocumentationSamples",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(name: "swift-stash", path: "$repository"),
        $crypto
    ],
    targets: [
$(printf '%s\n' "${targets[@]}")
    ],
    swiftLanguageModes: [.v6]
)
MANIFEST

# Start from the versions that SwiftStash itself is tested with.
[ ! -f Package.resolved ] || cp Package.resolved "$package/Package.resolved"

swift build --package-path "$package" --build-tests
swift test --package-path "$package" --skip-build
echo "Compiled the samples of ${#targets[@]} programs."
