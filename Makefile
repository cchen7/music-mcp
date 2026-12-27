ARCH := $(shell uname -m)
DERIVED_DATA ?= build/DerivedData
SOURCE_PACKAGES ?= build/SourcePackages
SWIFTPM_SCRATCH ?= build/swiftpm
SWIFTPM_CACHE ?= build/swiftpm-cache

.PHONY: generate build build-release dmg test

generate:
	python3 Scripts/generate_xcodeproj.py

build:
	xcodebuild \
		-project AgentDJ.xcodeproj \
		-scheme AgentDJ \
		-configuration Debug \
		-destination 'platform=macOS,arch=$(ARCH)' \
		-derivedDataPath $(DERIVED_DATA) \
		-clonedSourcePackagesDirPath $(SOURCE_PACKAGES) \
		-quiet \
		build

build-release:
	xcodebuild \
		-project AgentDJ.xcodeproj \
		-scheme AgentDJ \
		-configuration Release \
		-destination 'platform=macOS,arch=$(ARCH)' \
		-derivedDataPath $(DERIVED_DATA) \
		-clonedSourcePackagesDirPath $(SOURCE_PACKAGES) \
		-quiet \
		build

dmg:
	DERIVED_DATA=$(DERIVED_DATA) SOURCE_PACKAGES=$(SOURCE_PACKAGES) bash Scripts/package_dmg.sh

test: build
	python3 Scripts/generate_xcodeproj.py --check
	diff -r Skills/agentdj-homepod "$(DERIVED_DATA)/Build/Products/Debug/AgentDJ.app/Contents/Resources/agentdj-homepod"
	cat Skills/agentdj-homepod/scripts/homepod.swift Tests/HomePodSkill.swift | swift -module-cache-path $(DERIVED_DATA)/ModuleCache.noindex -D HOME_POD_TEST -
	swift test \
		--scratch-path $(SWIFTPM_SCRATCH) \
		--cache-path $(SWIFTPM_CACHE)
	AGENTDJ_DERIVED_DATA=$(DERIVED_DATA) python3 Scripts/smoke_stdio.py
