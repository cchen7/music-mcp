DERIVED_DATA ?= build/DerivedData
SOURCE_PACKAGES ?= build/SourcePackages
SWIFTPM_SCRATCH ?= build/swiftpm
SWIFTPM_CACHE ?= build/swiftpm-cache

.PHONY: generate build test

generate:
	python3 Scripts/generate_xcodeproj.py

build: generate
	xcodebuild \
		-project AgentDJ.xcodeproj \
		-scheme AgentDJ \
		-configuration Debug \
		-destination 'platform=macOS' \
		-derivedDataPath $(DERIVED_DATA) \
		-clonedSourcePackagesDirPath $(SOURCE_PACKAGES) \
		-quiet \
		build

test: build
	swift test --scratch-path $(SWIFTPM_SCRATCH) --cache-path $(SWIFTPM_CACHE)
	AGENTDJ_DERIVED_DATA=$(DERIVED_DATA) python3 Scripts/smoke_stdio.py
