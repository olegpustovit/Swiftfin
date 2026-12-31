# Swiftfin tvOS (Apple TV fork) developer commands.
#
#   make setup    install the tvOS toolchain, simulator, and local Jellyfin test server
#   make run      start the test server, then build and launch the app in the Apple TV Simulator
#   make test     run the native player UI tests against the test server
#   make device   build, sign, and install on a paired Apple TV
#
# Run `make help` for everything else.

SHELL := /bin/bash
SIM_NAME ?= Swiftfin Apple TV
DERIVED_DATA ?= .build/DerivedData
export SIM_NAME

.DEFAULT_GOAL := help

.PHONY: help
help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36mmake %-14s\033[0m %s\n", $$1, $$2}'

.PHONY: setup
setup: ## Install Xcode tvOS platform, tools, simulator, and the Jellyfin test server
	@Scripts/setup.sh
	@Scripts/simulator.sh create
	@Scripts/testserver.sh setup

.PHONY: run
run: server ## Start the test server, build, and launch Swiftfin in the Apple TV Simulator
	@Scripts/simulator.sh run

.PHONY: run-app
run-app: ## Build and launch in the simulator without starting the test server
	@Scripts/simulator.sh run

.PHONY: test
test: server ## Run native playback UI tests and playback regressions against the test server
	@Scripts/testserver.sh prepare-tests
	@$(MAKE) --no-print-directory ui-test TESTS="NativePlaybackTests PlaybackReliabilityTests PlaybackRegressionTests StateRegressionTests AppUXTests ItemMergeRegressionTests"

# Subtitle and track switching under a slow server. See Documentation/appletv-fork.md.
RELIABILITY_TESTS := SubtitleSwitchDuringSlowExtractionKeepsPlaying AudioSwitchDuringSlowExtractionResumes \
	HEVCSubtitlesMatchThePicture RapidTrackChangesEndOnTheLastChoice EachSubtitleTrackShowsItsOwnText SubtitlesOffHidesTheText

.PHONY: test-playback
test-playback: server ## Run only the playback reliability UI tests (slow subtitles, timing, track switching)
	@$(MAKE) --no-print-directory ui-test TESTS="$(addprefix PlaybackReliabilityTests/test,$(RELIABILITY_TESTS))"

PROXY_PORT ?= 8097

# The tests reach the server through the subtitle proxy. The app is removed first so it signs in through it.
.PHONY: ui-test
ui-test:
	@Scripts/simulator.sh create
	@mkdir -p .build
	@udid="$$(Scripts/simulator.sh udid)"; xcrun simctl bootstatus "$$udid" -b >/dev/null; \
		xcrun simctl uninstall "$$udid" "$$(sed -n 's/^PRODUCT_BUNDLE_IDENTIFIER *= *//p' XcodeConfig/DevelopmentTeam.xcconfig XcodeConfig/Shared.xcconfig 2>/dev/null | head -1)"
	@python3 Tools/subtitle_proxy.py --port $(PROXY_PORT) & proxy=$$!; trap 'kill $$proxy 2>/dev/null' EXIT; \
		set -o pipefail; TEST_RUNNER_JF_SERVER="http://localhost:$(PROXY_PORT)" xcodebuild test \
		-project Swiftfin.xcodeproj \
		-scheme "Swiftfin tvOS" \
		-destination "platform=tvOS Simulator,name=$(SIM_NAME)" \
		-derivedDataPath "$(DERIVED_DATA)" \
		-skipMacroValidation -skipPackagePluginValidation \
		-parallel-testing-enabled NO -collect-test-diagnostics never \
		$(foreach test,$(TESTS),-only-testing:"Swiftfin tvOS Screenshots/$(test)") \
		2>&1 | tee .build/test.log | grep -E "error:|Test Case .*(passed|failed)|\*\* TEST"

.PHONY: device
device: ## Build, sign, and install on a paired Apple TV (pair it in Xcode first)
	@Scripts/install-appletv.sh

.PHONY: test-paging
test-paging: server ## Verify loaded pages, focus and scroll through a real foreground refresh
	@python3 Scripts/prepare-paging-fixtures.py --count 250
	@Scripts/simulator.sh create
	set -o pipefail; xcodebuild test \
		-project Swiftfin.xcodeproj -scheme "Swiftfin tvOS" \
		-destination "platform=tvOS Simulator,name=$(SIM_NAME)" \
		-derivedDataPath "$(DERIVED_DATA)" \
		-skipMacroValidation -skipPackagePluginValidation \
		-parallel-testing-enabled NO -collect-test-diagnostics never \
		-only-testing:"Swiftfin tvOS Screenshots/PagingUXTests" \
		2>&1 | tee .build/test-paging.log | grep -E "error:|Test Case .*(passed|failed)|\*\* TEST"

.PHONY: testflight
testflight: test ## Run playback regressions, then archive and upload a tvOS build to TestFlight
	@$(MAKE) test-paging
	@Scripts/testflight.sh

.PHONY: server
server: ## Start the Jellyfin test server (http://localhost:8096)
	@Scripts/testserver.sh start

.PHONY: server-stop
server-stop: ## Stop the Jellyfin test server
	@Scripts/testserver.sh stop

.PHONY: server-status
server-status: ## Show whether the test server is running
	@Scripts/testserver.sh status

.PHONY: server-reset
server-reset: ## Delete the test server (binaries, media, data); run make setup again after
	@Scripts/testserver.sh reset

.PHONY: open
open: ## Open the project in Xcode
	@open Swiftfin.xcodeproj

.PHONY: clean
clean: ## Remove build output (.build/)
	rm -rf .build
