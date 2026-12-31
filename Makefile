# Override with a shell-quoted file list to check only changed Swift files.
SWIFT_FILES ?= .

SHELL := /bin/bash

SCHEME ?= SwiftStash-Package
IOS_DESTINATION ?= platform=iOS Simulator,name=iPhone 18 Pro,OS=27.3
TVOS_DESTINATION ?= platform=tvOS Simulator,name=Apple TV 4K (4th generation),OS=27.3
WATCHOS_DESTINATION ?= platform=watchOS Simulator,name=Apple Watch Series 12 (46mm),OS=27.3
VISIONOS_DESTINATION ?= platform=visionOS Simulator,name=Apple Vision Pro,OS=27.3

.PHONY: setup lint format documentation test-documentation-samples \
	test test-swift test-linux test-macos test-ios test-tvos \
	test-watchos test-visionos test-apple test-all

setup:

	brew bundle install
	mint bootstrap
	lefthook install

lint: lint-workflows

	mint run --no-install nicklockwood/SwiftFormat $(SWIFT_FILES) --lint --config .swiftformat --quiet
	mint run --no-install realm/SwiftLint lint --config .swiftlint.yml --quiet --force-exclude $(SWIFT_FILES)

format:

	mint run --no-install nicklockwood/SwiftFormat $(SWIFT_FILES) --config .swiftformat --quiet
	mint run --no-install realm/SwiftLint lint --config .swiftlint.yml --fix --quiet --force-exclude $(SWIFT_FILES)

documentation:

	bash Scripts/build-documentation.sh

test-documentation-samples:

	bash Scripts/check-documentation-samples.sh

test-linux:
	docker run \
		--rm \
		-v "$(PWD):/workspace" \
		-w /workspace \
		swift:6.4 \
		bash -c 'swift test --scratch-path .build/linux'

test-macos: test-swift

test-ios:
	set -o pipefail && \
	xcodebuild test \
		-scheme "$(SCHEME)" \
		-destination "$(IOS_DESTINATION)" | mint run --no-install cpisciotta/xcbeautify -q

test-swift:
	set -o pipefail && \
	swift test | mint run --no-install cpisciotta/xcbeautify -q

test: test-swift

test-tvos:
	set -o pipefail && \
	xcodebuild test \
		-scheme "$(SCHEME)" \
		-destination "$(TVOS_DESTINATION)" | mint run --no-install cpisciotta/xcbeautify -q

test-watchos:
	set -o pipefail && \
	xcodebuild test \
		-scheme "$(SCHEME)" \
		-destination "$(WATCHOS_DESTINATION)" | mint run --no-install cpisciotta/xcbeautify -q

test-visionos:
	set -o pipefail && \
	xcodebuild test \
		-scheme "$(SCHEME)" \
		-destination "$(VISIONOS_DESTINATION)" | mint run --no-install cpisciotta/xcbeautify -q

test-apple: test-macos test-ios test-tvos test-watchos test-visionos

test-all: test-apple test-linux

.PHONY: lint-workflows

lint-workflows:
	actionlint
