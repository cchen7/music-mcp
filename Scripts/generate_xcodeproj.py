#!/usr/bin/env python3
"""Deterministically generate AgentDJ.xcodeproj referencing the local Swift package."""

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROJ_DIR = ROOT / "AgentDJ.xcodeproj"
PBXPROJ = PROJ_DIR / "project.pbxproj"

PBX_CONTENT = """// !$*UTF8*$!
{
	archiveVersion = 1;
	classes = {
	};
	objectVersion = 56;
	objects = {

/* Begin PBXBuildFile section */
		A10000000000000000000001 /* AgentDJMain.swift in Sources */ = {isa = PBXBuildFile; fileRef = A20000000000000000000001 /* AgentDJMain.swift */; };
		A10000000000000000000002 /* MCPCore in Frameworks */ = {isa = PBXBuildFile; productRef = A70000000000000000000001 /* MCPCore */; };
		A10000000000000000000003 /* Music in Frameworks */ = {isa = PBXBuildFile; productRef = A70000000000000000000002 /* Music */; };
		A10000000000000000000004 /* Transport in Frameworks */ = {isa = PBXBuildFile; productRef = A70000000000000000000003 /* Transport */; };
		A10000000000000000000005 /* MenuBarPanelView.swift in Sources */ = {isa = PBXBuildFile; fileRef = A20000000000000000000006 /* MenuBarPanelView.swift */; };
		A10000000000000000000006 /* Assets.xcassets in Resources */ = {isa = PBXBuildFile; fileRef = A20000000000000000000007 /* Assets.xcassets */; };
		A10000000000000000000007 /* ConsentAndSettingsWindows.swift in Sources */ = {isa = PBXBuildFile; fileRef = A20000000000000000000008 /* ConsentAndSettingsWindows.swift */; };
		A10000000000000000000008 /* ConnectionAndOnboardingWindows.swift in Sources */ = {isa = PBXBuildFile; fileRef = A20000000000000000000009 /* ConnectionAndOnboardingWindows.swift */; };
		A10000000000000000000009 /* AppLocalization.swift in Sources */ = {isa = PBXBuildFile; fileRef = A20000000000000000000010 /* AppLocalization.swift */; };
		A10000000000000000000010 /* GeneralAndAboutSettingsView.swift in Sources */ = {isa = PBXBuildFile; fileRef = A20000000000000000000011 /* GeneralAndAboutSettingsView.swift */; };
		A10000000000000000000011 /* Localizable.xcstrings in Resources */ = {isa = PBXBuildFile; fileRef = A20000000000000000000012 /* Localizable.xcstrings */; };
		A10000000000000000000012 /* InfoPlist.xcstrings in Resources */ = {isa = PBXBuildFile; fileRef = A20000000000000000000013 /* InfoPlist.xcstrings */; };
		A10000000000000000000013 /* ScreenshotShowcaseExporter.swift in Sources */ = {isa = PBXBuildFile; fileRef = A20000000000000000000014 /* ScreenshotShowcaseExporter.swift */; };
		A10000000000000000000014 /* ThirdPartyNotices.txt in Resources */ = {isa = PBXBuildFile; fileRef = A20000000000000000000015 /* ThirdPartyNotices.txt */; };
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
		A20000000000000000000001 /* AgentDJMain.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = App/AgentDJMain.swift; sourceTree = "<group>"; };
		A20000000000000000000002 /* Info.plist */ = {isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = App/Info.plist; sourceTree = "<group>"; };
		A20000000000000000000003 /* AgentDJ.entitlements */ = {isa = PBXFileReference; lastKnownFileType = text.plist.entitlements; path = App/AgentDJ.entitlements; sourceTree = "<group>"; };
		A20000000000000000000004 /* Base.xcconfig */ = {isa = PBXFileReference; lastKnownFileType = text.xcconfig; path = Config/Base.xcconfig; sourceTree = "<group>"; };
		A20000000000000000000005 /* AgentDJ.app */ = {isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = AgentDJ.app; sourceTree = BUILT_PRODUCTS_DIR; };
		A20000000000000000000006 /* MenuBarPanelView.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = App/MenuBarPanelView.swift; sourceTree = "<group>"; };
		A20000000000000000000007 /* Assets.xcassets */ = {isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = App/Assets.xcassets; sourceTree = "<group>"; };
		A20000000000000000000008 /* ConsentAndSettingsWindows.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = App/ConsentAndSettingsWindows.swift; sourceTree = "<group>"; };
		A20000000000000000000009 /* ConnectionAndOnboardingWindows.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = App/ConnectionAndOnboardingWindows.swift; sourceTree = "<group>"; };
		A20000000000000000000010 /* AppLocalization.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = App/AppLocalization.swift; sourceTree = "<group>"; };
		A20000000000000000000011 /* GeneralAndAboutSettingsView.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = App/GeneralAndAboutSettingsView.swift; sourceTree = "<group>"; };
		A20000000000000000000012 /* Localizable.xcstrings */ = {isa = PBXFileReference; lastKnownFileType = text.json.xcstrings; path = App/Localizable.xcstrings; sourceTree = "<group>"; };
		A20000000000000000000013 /* InfoPlist.xcstrings */ = {isa = PBXFileReference; lastKnownFileType = text.json.xcstrings; path = App/InfoPlist.xcstrings; sourceTree = "<group>"; };
		A20000000000000000000014 /* ScreenshotShowcaseExporter.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = App/ScreenshotShowcaseExporter.swift; sourceTree = "<group>"; };
		A20000000000000000000015 /* ThirdPartyNotices.txt */ = {isa = PBXFileReference; lastKnownFileType = text; path = App/ThirdPartyNotices.txt; sourceTree = "<group>"; };
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
		A30000000000000000000001 /* Frameworks */ = {
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
				A10000000000000000000002 /* MCPCore in Frameworks */,
				A10000000000000000000003 /* Music in Frameworks */,
				A10000000000000000000004 /* Transport in Frameworks */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
		A40000000000000000000001 = {
			isa = PBXGroup;
			children = (
				A20000000000000000000001 /* AgentDJMain.swift */,
				A20000000000000000000006 /* MenuBarPanelView.swift */,
				A20000000000000000000008 /* ConsentAndSettingsWindows.swift */,
				A20000000000000000000009 /* ConnectionAndOnboardingWindows.swift */,
				A20000000000000000000010 /* AppLocalization.swift */,
				A20000000000000000000011 /* GeneralAndAboutSettingsView.swift */,
				A20000000000000000000014 /* ScreenshotShowcaseExporter.swift */,
				A20000000000000000000012 /* Localizable.xcstrings */,
				A20000000000000000000013 /* InfoPlist.xcstrings */,
				A20000000000000000000015 /* ThirdPartyNotices.txt */,
				A20000000000000000000007 /* Assets.xcassets */,
				A20000000000000000000002 /* Info.plist */,
				A20000000000000000000003 /* AgentDJ.entitlements */,
				A20000000000000000000004 /* Base.xcconfig */,
				A40000000000000000000002 /* Products */,
			);
			sourceTree = "<group>";
		};
		A40000000000000000000002 /* Products */ = {
			isa = PBXGroup;
			children = (
				A20000000000000000000005 /* AgentDJ.app */,
			);
			name = Products;
			sourceTree = "<group>";
		};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
		A50000000000000000000001 /* AgentDJ */ = {
			isa = PBXNativeTarget;
			buildConfigurationList = A80000000000000000000002 /* Build configuration list for PBXNativeTarget "AgentDJ" */;
			buildPhases = (
				A50000000000000000000002 /* Sources */,
				A30000000000000000000001 /* Frameworks */,
				A50000000000000000000003 /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = AgentDJ;
			packageProductDependencies = (
				A70000000000000000000001 /* MCPCore */,
				A70000000000000000000002 /* Music */,
				A70000000000000000000003 /* Transport */,
			);
			productName = AgentDJ;
			productReference = A20000000000000000000005 /* AgentDJ.app */;
			productType = "com.apple.product-type.application";
		};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
		A60000000000000000000001 /* Project object */ = {
			isa = PBXProject;
			attributes = {
				BuildIndependentTargetsInParallel = 1;
				LastSwiftUpdateCheck = 1630;
				LastUpgradeCheck = 1630;
			};
			buildConfigurationList = A80000000000000000000001 /* Build configuration list for PBXProject "AgentDJ" */;
			compatibilityVersion = "Xcode 15.0";
			developmentRegion = zh_CN;
			hasScannedForEncodings = 0;
			knownRegions = (
				en,
				"zh-Hans",
				zh_CN,
			);
			mainGroup = A40000000000000000000001;
			packageReferences = (
				A60000000000000000000002 /* XCLocalSwiftPackageReference "." */,
			);
			productRefGroup = A40000000000000000000002 /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				A50000000000000000000001 /* AgentDJ */,
			);
		};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
		A50000000000000000000003 /* Resources */ = {
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
				A10000000000000000000006 /* Assets.xcassets in Resources */,
				A10000000000000000000011 /* Localizable.xcstrings in Resources */,
				A10000000000000000000012 /* InfoPlist.xcstrings in Resources */,
				A10000000000000000000014 /* ThirdPartyNotices.txt in Resources */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
		A50000000000000000000002 /* Sources */ = {
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
				A10000000000000000000001 /* AgentDJMain.swift in Sources */,
				A10000000000000000000005 /* MenuBarPanelView.swift in Sources */,
				A10000000000000000000007 /* ConsentAndSettingsWindows.swift in Sources */,
				A10000000000000000000008 /* ConnectionAndOnboardingWindows.swift in Sources */,
				A10000000000000000000009 /* AppLocalization.swift in Sources */,
				A10000000000000000000010 /* GeneralAndAboutSettingsView.swift in Sources */,
				A10000000000000000000013 /* ScreenshotShowcaseExporter.swift in Sources */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
		A90000000000000000000001 /* Debug */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				MACOSX_DEPLOYMENT_TARGET = 14.0;
				ONLY_ACTIVE_ARCH = YES;
				SDKROOT = macosx;
				SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;
				SWIFT_OPTIMIZATION_LEVEL = "-Onone";
				SWIFT_VERSION = 6.0;
			};
			name = Debug;
		};
		A90000000000000000000002 /* Release */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				COPY_PHASE_STRIP = YES;
				DEAD_CODE_STRIPPING = YES;
				DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
				DEPLOYMENT_POSTPROCESSING = YES;
				MACOSX_DEPLOYMENT_TARGET = 14.0;
				SDKROOT = macosx;
				STRIP_INSTALLED_PRODUCT = YES;
				STRIP_STYLE = all;
				SWIFT_COMPILATION_MODE = wholemodule;
				SWIFT_OPTIMIZATION_LEVEL = "-O";
				SWIFT_VERSION = 6.0;
			};
			name = Release;
		};
		A90000000000000000000003 /* Debug */ = {
			isa = XCBuildConfiguration;
			baseConfigurationReference = A20000000000000000000004 /* Base.xcconfig */;
			buildSettings = {
				ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS = YES;
				COMBINE_HIDPI_IMAGES = YES;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/../Frameworks",
				);
			};
			name = Debug;
		};
		A90000000000000000000004 /* Release */ = {
			isa = XCBuildConfiguration;
			baseConfigurationReference = A20000000000000000000004 /* Base.xcconfig */;
			buildSettings = {
				ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS = YES;
				COMBINE_HIDPI_IMAGES = YES;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/../Frameworks",
				);
			};
			name = Release;
		};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
		A80000000000000000000001 /* Build configuration list for PBXProject "AgentDJ" */ = {
			isa = XCConfigurationList;
			buildConfigurations = (
				A90000000000000000000001 /* Debug */,
				A90000000000000000000002 /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		};
		A80000000000000000000002 /* Build configuration list for PBXNativeTarget "AgentDJ" */ = {
			isa = XCConfigurationList;
			buildConfigurations = (
				A90000000000000000000003 /* Debug */,
				A90000000000000000000004 /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		};
/* End XCConfigurationList section */

/* Begin XCLocalSwiftPackageReference section */
		A60000000000000000000002 /* XCLocalSwiftPackageReference "." */ = {
			isa = XCLocalSwiftPackageReference;
			relativePath = .;
		};
/* End XCLocalSwiftPackageReference section */

/* Begin XCSwiftPackageProductDependency section */
		A70000000000000000000001 /* MCPCore */ = {
			isa = XCSwiftPackageProductDependency;
			package = A60000000000000000000002 /* XCLocalSwiftPackageReference "." */;
			productName = MCPCore;
		};
		A70000000000000000000002 /* Music */ = {
			isa = XCSwiftPackageProductDependency;
			package = A60000000000000000000002 /* XCLocalSwiftPackageReference "." */;
			productName = Music;
		};
		A70000000000000000000003 /* Transport */ = {
			isa = XCSwiftPackageProductDependency;
			package = A60000000000000000000002 /* XCLocalSwiftPackageReference "." */;
			productName = Transport;
		};
/* End XCSwiftPackageProductDependency section */
	};
	rootObject = A60000000000000000000001 /* Project object */;
}
"""

SCHEME_DIR = PROJ_DIR / "xcshareddata" / "xcschemes"
SCHEME_FILE = SCHEME_DIR / "AgentDJ.xcscheme"
SCHEME_CONTENT = """<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1630"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "A50000000000000000000001"
               BuildableName = "AgentDJ.app"
               BlueprintName = "AgentDJ"
               ReferencedContainer = "container:AgentDJ.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "A50000000000000000000001"
            BuildableName = "AgentDJ.app"
            BlueprintName = "AgentDJ"
            ReferencedContainer = "container:AgentDJ.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
</Scheme>
"""


def main() -> int:
    import sys

    if "--check" in sys.argv[1:]:
        ok = (
            PBXPROJ.is_file()
            and SCHEME_FILE.is_file()
            and PBXPROJ.read_text(encoding="utf-8") == PBX_CONTENT
            and SCHEME_FILE.read_text(encoding="utf-8") == SCHEME_CONTENT
        )
        if not ok:
            print("AgentDJ.xcodeproj is out of sync; run `make generate`.", file=sys.stderr)
            return 1
        return 0

    SCHEME_DIR.mkdir(parents=True, exist_ok=True)
    PBXPROJ.write_text(PBX_CONTENT, encoding="utf-8")
    SCHEME_FILE.write_text(SCHEME_CONTENT, encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
