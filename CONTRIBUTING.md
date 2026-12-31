# Contributing

## Development

Install the contributor tools and Git hooks with:

```sh
make setup
```

This installs the Homebrew and Mint dependencies declared by the project and configures [Lefthook](https://github.com/evilmartians/lefthook). Lefthook runs the repository's configured checks from Git hooks so formatting and lint issues are caught before changes are committed.

The `Makefile` provides the common development commands:

```sh
make test          # Run the Swift package tests
make lint          # Check the Swift sources with SwiftFormat and SwiftLint
make format        # Apply SwiftFormat and SwiftLint fixes
make documentation # Build the API documentation
make test-documentation-samples # Compile the Swift samples of the documentation
make test-all      # Test all supported Apple platforms and Linux
```

For a direct SwiftPM test run, use:

```sh
swift test
```

## Changelog

Describe user-visible changes in the Unreleased section of [CHANGELOG.md](CHANGELOG.md). When publishing a release, move those entries under a heading for the new version.

## Documentation

The guides are Markdown files in [Documentation/Site](Documentation/Site). The [central documentation repository](https://github.com/modern-swift-dev/docs) builds them and the API reference into the website. Its README explains how guides are organized and how to preview them. A change appears on the website after the next release of this package.

The README of this repository only introduces the package. Put everything else in a guide.

Run `make test-documentation-samples` after changing a page. It compiles every Swift sample of the README and the guides against this checkout, with warnings as errors, and runs the sample tests. The samples of a page form one program, so a sample can use what the page showed before it. Put `<!-- separate example -->` above a sample that starts over, and `<!-- not compiled: reason -->` above one that is not code to run. Samples with the title `Package.swift` are skipped.

CI runs the check on Linux, which has no Security framework, so it skips the Keychain sample of the encryption guide. Run the check on macOS after changing that sample.
