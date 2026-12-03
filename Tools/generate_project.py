import hashlib
from pathlib import Path

ROOT = Path("/Users/jrfeng/Documents/WhaleSong")
APP_DIR = ROOT / "WhaleSong"
TEST_DIR = ROOT / "WhaleSongTests"

def uid(key: str) -> str:
    return hashlib.md5(key.encode()).hexdigest()[:24].upper()

def q(value: str) -> str:
    if value == "":
        return '""'
    safe = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_./$()")
    if all(c in safe for c in value) and not value.startswith("$"):
        return value
    if value.startswith("$(") and value.endswith(")") and all(c in safe for c in value):
        return value
    return '"' + value.replace('\\', '\\\\').replace('"', '\\"') + '"'

APP_SWIFT = [p for p in sorted(APP_DIR.rglob("*.swift")) if p.name != "Test.swift"]
TEST_SWIFT = sorted(TEST_DIR.rglob("*.swift"))

MOBILE_SWIFT = sorted((APP_DIR / "Mobile").rglob("*.swift"))
SHARED_NAMES = {
    "Enums.swift", "LibraryFolder.swift", "Playlist.swift", "Track.swift",
    "AudioSpectrumTap.swift", "CloudFileMonitor.swift", "LibraryActions.swift",
    "PlayerController.swift", "PlaylistTransfer.swift", "SpectrumAnalyzer.swift",
    "Formatting.swift", "MetadataTextRepair.swift", "StoreLocation.swift",
}
IOS_ONLY_NAMES = {p.name for p in MOBILE_SWIFT}
MAC_ONLY_NAMES = {
    p.name for p in APP_SWIFT
    if p.name not in SHARED_NAMES and p.name not in IOS_ONLY_NAMES
}
APP_ICON = APP_DIR / "Resources" / "AppIcon.icns"
LOCALIZABLE = APP_DIR / "Resources" / "Localizable.xcstrings"
INFOPLIST_STRINGS = APP_DIR / "Resources" / "InfoPlist.xcstrings"
CATALOGS = [LOCALIZABLE, INFOPLIST_STRINGS]

# ---- groups: directory -> children keys ----
groups = {}
def group_key(rel: str) -> str:
    return uid("group:" + (rel or "root"))

def add_group(rel: str):
    if rel in groups:
        return
    groups[rel] = []
    parent = str(Path(rel).parent) if rel else ""
    if rel:
        add_group(parent if parent != "." else "")
        groups[parent if parent != "." else ""].append(("group", rel))

add_group("")
for path in APP_SWIFT + TEST_SWIFT + [APP_ICON] + CATALOGS:
    rel = str(path.relative_to(ROOT))
    parent = str(Path(rel).parent)
    add_group(parent)
    groups[parent].append(("file", rel))

# add Info.plist reference but not to build phases
info_rel = str((APP_DIR / "Resources" / "Info.plist").relative_to(ROOT))
add_group(str(Path(info_rel).parent))
groups[str(Path(info_rel).parent)].append(("file", info_rel))

app_product_key = uid("product:app")
test_product_key = uid("product:test")
products_group = uid("group:products")

def file_key(rel: str) -> str:
    return uid("fileref:" + rel)

def build_key(rel: str, phase: str) -> str:
    return uid(f"buildfile:{phase}:{rel}")

def file_type(rel: str) -> str:
    if rel.endswith(".swift"):
        return "sourcecode.swift"
    if rel.endswith(".plist"):
        return "text.plist.xml"
    if rel.endswith(".icns"):
        return "image.icns"
    if rel.endswith(".xcstrings"):
        return "text.json.xcstrings"
    return "file"

lines = []
def w(s=""):
    lines.append(s)

w("// !$*UTF8*$!")
w("{")
w("\tarchiveVersion = 1;")
w("\tclasses = {")
w("\t};")
w("\tobjectVersion = 56;")
w("\tobjects = {")
w("")

# PBXBuildFile
w("/* Begin PBXBuildFile section */")
for rel in [str(p.relative_to(ROOT)) for p in APP_SWIFT]:
    w(f"\t\t{build_key(rel, 'app')} /* {Path(rel).name} in Sources */ = {{isa = PBXBuildFile; fileRef = {file_key(rel)} /* {Path(rel).name} */; }};")
for rel in [str(p.relative_to(ROOT)) for p in TEST_SWIFT]:
    w(f"\t\t{build_key(rel, 'test')} /* {Path(rel).name} in Sources */ = {{isa = PBXBuildFile; fileRef = {file_key(rel)} /* {Path(rel).name} */; }};")
icon_rel = str(APP_ICON.relative_to(ROOT))
w(f"\t\t{build_key(icon_rel, 'res')} /* {APP_ICON.name} in Resources */ = {{isa = PBXBuildFile; fileRef = {file_key(icon_rel)} /* {APP_ICON.name} */; }};")
for catalog in CATALOGS:
    catalog_rel = str(catalog.relative_to(ROOT))
    w(f"\t\t{build_key(catalog_rel, 'res')} /* {catalog.name} in Resources */ = {{isa = PBXBuildFile; fileRef = {file_key(catalog_rel)} /* {catalog.name} */; }};")
w("/* End PBXBuildFile section */")
w("")

# PBXFileReference
w("/* Begin PBXFileReference section */")
w(f"\t\t{app_product_key} /* WhaleSong.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = WhaleSong.app; sourceTree = BUILT_PRODUCTS_DIR; }};")
w(f"\t\t{test_product_key} /* WhaleSongTests.xctest */ = {{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = WhaleSongTests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }};")
for path in APP_SWIFT + TEST_SWIFT + [APP_ICON, APP_DIR / "Resources" / "Info.plist"] + CATALOGS:
    rel = str(path.relative_to(ROOT))
    w(f"\t\t{file_key(rel)} /* {path.name} */ = {{isa = PBXFileReference; lastKnownFileType = {file_type(rel)}; path = {q(path.name)}; sourceTree = \"<group>\"; }};")
w("/* End PBXFileReference section */")
w("")

# PBXFrameworksBuildPhase
w("/* Begin PBXFrameworksBuildPhase section */")
app_frameworks = uid("phase:frameworks:app")
test_frameworks = uid("phase:frameworks:test")
w(f"\t\t{app_frameworks} /* Frameworks */ = {{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ( ); runOnlyForDeploymentPostprocessing = 0; }};")
w(f"\t\t{test_frameworks} /* Frameworks */ = {{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ( ); runOnlyForDeploymentPostprocessing = 0; }};")
w("/* End PBXFrameworksBuildPhase section */")
w("")

# PBXGroup
w("/* Begin PBXGroup section */")
root_key = group_key("")
w(f"\t\t{root_key} = {{")
w("\t\t\tisa = PBXGroup;")
w("\t\t\tchildren = (")
for kind, rel in groups[""]:
    if kind == "group":
        w(f"\t\t\t\t{group_key(rel)} /* {Path(rel).name} */,")
w(f"\t\t\t\t{products_group} /* Products */,")
w("\t\t\t);")
w("\t\t\tsourceTree = \"<group>\";")
w("\t\t};")
w(f"\t\t{products_group} /* Products */ = {{")
w("\t\t\tisa = PBXGroup;")
w("\t\t\tchildren = (")
w(f"\t\t\t\t{app_product_key} /* WhaleSong.app */,")
w(f"\t\t\t\t{test_product_key} /* WhaleSongTests.xctest */,")
w("\t\t\t);")
w("\t\t\tname = Products;")
w("\t\t\tsourceTree = \"<group>\";")
w("\t\t};")
for rel in sorted(k for k in groups if k):
    children = groups[rel]
    if not children:
        continue
    w(f"\t\t{group_key(rel)} /* {Path(rel).name} */ = {{")
    w("\t\t\tisa = PBXGroup;")
    w("\t\t\tchildren = (")
    for kind, child in sorted(children, key=lambda c: (c[0] != "group", c[1])):
        if kind == "group":
            w(f"\t\t\t\t{group_key(child)} /* {Path(child).name} */,")
        else:
            w(f"\t\t\t\t{file_key(child)} /* {Path(child).name} */,")
    w("\t\t\t);")
    w(f"\t\t\tpath = {q(Path(rel).name)};")
    w("\t\t\tsourceTree = \"<group>\";")
    w("\t\t};")
w("/* End PBXGroup section */")
w("")

# PBXNativeTarget
app_target = uid("target:app")
test_target = uid("target:test")
app_sources = uid("phase:sources:app")
app_resources = uid("phase:resources:app")
test_sources = uid("phase:sources:test")
app_cfg_list = uid("cfglist:app")
test_cfg_list = uid("cfglist:test")
project_key = uid("project")

w("/* Begin PBXNativeTarget section */")
w(f"\t\t{app_target} /* WhaleSong */ = {{")
w("\t\t\tisa = PBXNativeTarget;")
w(f"\t\t\tbuildConfigurationList = {app_cfg_list} /* Build configuration list for PBXNativeTarget \"WhaleSong\" */;")
w("\t\t\tbuildPhases = (")
w(f"\t\t\t\t{app_sources} /* Sources */,")
w(f"\t\t\t\t{app_frameworks} /* Frameworks */,")
w(f"\t\t\t\t{app_resources} /* Resources */,")
w("\t\t\t);")
w("\t\t\tbuildRules = ( );")
w("\t\t\tdependencies = ( );")
w("\t\t\tname = WhaleSong;")
w("\t\t\tproductName = WhaleSong;")
w(f"\t\t\tproductReference = {app_product_key} /* WhaleSong.app */;")
w("\t\t\tproductType = \"com.apple.product-type.application\";")
w("\t\t};")
w(f"\t\t{test_target} /* WhaleSongTests */ = {{")
w("\t\t\tisa = PBXNativeTarget;")
w(f"\t\t\tbuildConfigurationList = {test_cfg_list} /* Build configuration list for PBXNativeTarget \"WhaleSongTests\" */;")
w("\t\t\tbuildPhases = (")
w(f"\t\t\t\t{test_sources} /* Sources */,")
w(f"\t\t\t\t{test_frameworks} /* Frameworks */,")
w("\t\t\t);")
w("\t\t\tbuildRules = ( );")
w("\t\t\tdependencies = (")
w(f"\t\t\t\t{uid('dep:test')} /* PBXTargetDependency */,")
w("\t\t\t);")
w("\t\t\tname = WhaleSongTests;")
w("\t\t\tproductName = WhaleSongTests;")
w(f"\t\t\tproductReference = {test_product_key} /* WhaleSongTests.xctest */;")
w("\t\t\tproductType = \"com.apple.product-type.bundle.unit-test\";")
w("\t\t};")
w("/* End PBXNativeTarget section */")
w("")

# PBXProject
project_cfg_list = uid("cfglist:project")
w("/* Begin PBXProject section */")
w(f"\t\t{project_key} /* Project object */ = {{")
w("\t\t\tisa = PBXProject;")
w("\t\t\tattributes = {")
w("\t\t\t\tBuildIndependentTargetsInParallel = 1;")
w("\t\t\t\tLastSwiftUpdateCheck = 1600;")
w("\t\t\t\tLastUpgradeCheck = 1600;")
w("\t\t\t\tTargetAttributes = {")
w(f"\t\t\t\t\t{app_target} = {{")
w("\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;")
w("\t\t\t\t\t};")
w(f"\t\t\t\t\t{test_target} = {{")
w("\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;")
w(f"\t\t\t\t\t\tTestTargetID = {app_target};")
w("\t\t\t\t\t};")
w("\t\t\t\t};")
w("\t\t\t};")
w(f"\t\t\tbuildConfigurationList = {project_cfg_list} /* Build configuration list for PBXProject \"WhaleSong\" */;")
w("\t\t\tcompatibilityVersion = \"Xcode 14.0\";")
w("\t\t\tdevelopmentRegion = \"zh-Hans\";")
w("\t\t\thasScannedForEncodings = 0;")
w("\t\t\tknownRegions = (")
w("\t\t\t\ten,")
w("\t\t\t\t\"zh-Hans\",")
w("\t\t\t\tBase,")
w("\t\t\t);")
w(f"\t\t\tmainGroup = {root_key};")
w(f"\t\t\tproductRefGroup = {products_group} /* Products */;")
w("\t\t\tprojectDirPath = \"\";")
w("\t\t\tprojectRoot = \"\";")
w("\t\t\ttargets = (")
w(f"\t\t\t\t{app_target} /* WhaleSong */,")
w(f"\t\t\t\t{test_target} /* WhaleSongTests */,")
w("\t\t\t);")
w("\t\t};")
w("/* End PBXProject section */")
w("")

# PBXResourcesBuildPhase
w("/* Begin PBXResourcesBuildPhase section */")
w(f"\t\t{app_resources} /* Resources */ = {{")
w("\t\t\tisa = PBXResourcesBuildPhase;")
w("\t\t\tbuildActionMask = 2147483647;")
w("\t\t\tfiles = (")
w(f"\t\t\t\t{build_key(icon_rel, 'res')} /* {APP_ICON.name} in Resources */,")
for catalog in CATALOGS:
    catalog_rel = str(catalog.relative_to(ROOT))
    w(f"\t\t\t\t{build_key(catalog_rel, 'res')} /* {catalog.name} in Resources */,")
w("\t\t\t);")
w("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
w("\t\t};")
w("/* End PBXResourcesBuildPhase section */")
w("")

# PBXSourcesBuildPhase
w("/* Begin PBXSourcesBuildPhase section */")
w(f"\t\t{app_sources} /* Sources */ = {{")
w("\t\t\tisa = PBXSourcesBuildPhase;")
w("\t\t\tbuildActionMask = 2147483647;")
w("\t\t\tfiles = (")
for path in APP_SWIFT:
    rel = str(path.relative_to(ROOT))
    w(f"\t\t\t\t{build_key(rel, 'app')} /* {path.name} in Sources */,")
w("\t\t\t);")
w("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
w("\t\t};")
w(f"\t\t{test_sources} /* Sources */ = {{")
w("\t\t\tisa = PBXSourcesBuildPhase;")
w("\t\t\tbuildActionMask = 2147483647;")
w("\t\t\tfiles = (")
for path in TEST_SWIFT:
    rel = str(path.relative_to(ROOT))
    w(f"\t\t\t\t{build_key(rel, 'test')} /* {path.name} in Sources */,")
w("\t\t\t);")
w("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
w("\t\t};")
w("/* End PBXSourcesBuildPhase section */")
w("")

# Target dependency + proxy
w("/* Begin PBXContainerItemProxy section */")
proxy = uid("proxy:test")
w(f"\t\t{proxy} /* PBXContainerItemProxy */ = {{")
w("\t\t\tisa = PBXContainerItemProxy;")
w(f"\t\t\tcontainerPortal = {project_key} /* Project object */;")
w("\t\t\tproxyType = 1;")
w(f"\t\t\tremoteGlobalIDString = {app_target};")
w("\t\t\tremoteInfo = WhaleSong;")
w("\t\t};")
w("/* End PBXContainerItemProxy section */")
w("")
w("/* Begin PBXTargetDependency section */")
w(f"\t\t{uid('dep:test')} /* PBXTargetDependency */ = {{")
w("\t\t\tisa = PBXTargetDependency;")
w(f"\t\t\ttarget = {app_target} /* WhaleSong */;")
w(f"\t\t\ttargetProxy = {proxy} /* PBXContainerItemProxy */;")
w("\t\t};")
w("/* End PBXTargetDependency section */")
w("")

# Build configurations
def project_settings(debug: bool) -> list:
    common = [
        ("ALWAYS_SEARCH_USER_PATHS", "NO"),
        ("ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS", "YES"),
        ("CLANG_ANALYZER_NONNULL", "YES"),
        ("CLANG_ENABLE_MODULES", "YES"),
        ("CLANG_ENABLE_OBJC_ARC", "YES"),
        ("COPY_PHASE_STRIP", "NO"),
        ("ENABLE_STRICT_OBJC_MSGSEND", "YES"),
        ("GCC_C_LANGUAGE_STANDARD", "gnu17"),
        ("GCC_NO_COMMON_BLOCKS", "YES"),
        ("MACOSX_DEPLOYMENT_TARGET", "14.0"),
        ("SDKROOT", "auto"),
        ("SWIFT_VERSION", "5.0"),
        ("SWIFT_STRICT_CONCURRENCY", "minimal"),
    ]
    if debug:
        common += [
            ("DEBUG_INFORMATION_FORMAT", "dwarf"),
            ("ENABLE_TESTABILITY", "YES"),
            ("GCC_OPTIMIZATION_LEVEL", "0"),
            ("GCC_PREPROCESSOR_DEFINITIONS", "(\"DEBUG=1\", \"$(inherited)\")"),
            ("MTL_ENABLE_DEBUG_INFO", "INCLUDE_SOURCE"),
            ("ONLY_ACTIVE_ARCH", "YES"),
            ("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "DEBUG"),
            ("SWIFT_OPTIMIZATION_LEVEL", "\"-Onone\""),
        ]
    else:
        common += [
            ("DEBUG_INFORMATION_FORMAT", "\"dwarf-with-dsym\""),
            ("ENABLE_NS_ASSERTIONS", "NO"),
            ("MTL_ENABLE_DEBUG_INFO", "NO"),
            ("SWIFT_COMPILATION_MODE", "wholemodule"),
            ("SWIFT_OPTIMIZATION_LEVEL", "\"-O\""),
        ]
    return common

def app_settings(debug: bool) -> list:
    settings = [
        ("CODE_SIGN_IDENTITY", "\"-\""),
        ("CODE_SIGN_STYLE", "Manual"),
        ("COMBINE_HIDPI_IMAGES", "YES"),
        ("CURRENT_PROJECT_VERSION", "1"),
        ("ENABLE_HARDENED_RUNTIME", "NO"),
        ("GENERATE_INFOPLIST_FILE", "NO"),
        ("INFOPLIST_FILE", "WhaleSong/Resources/Info.plist"),
        ("LOCALIZATION_PREFERS_STRING_CATALOGS", "YES"),
        ("LD_RUNPATH_SEARCH_PATHS", "(\"$(inherited)\", \"@executable_path/../Frameworks\")"),
        ("MARKETING_VERSION", "1.0"),
        ("PRODUCT_BUNDLE_IDENTIFIER", "local.whalesong"),
        ("PRODUCT_NAME", "\"$(TARGET_NAME)\""),
        ("SWIFT_EMIT_LOC_STRINGS", "YES"),
        ("SDKROOT", "auto"),
        ("SUPPORTED_PLATFORMS", "\"macosx iphoneos iphonesimulator\""),
        ("TARGETED_DEVICE_FAMILY", "\"1,2\""),
        ("IPHONEOS_DEPLOYMENT_TARGET", "17.0"),
        ("SUPPORTS_MACCATALYST", "NO"),
        ("EXCLUDED_SOURCE_FILE_NAMES[sdk=iphoneos*]", q(" ".join(sorted(MAC_ONLY_NAMES)))),
        ("EXCLUDED_SOURCE_FILE_NAMES[sdk=iphonesimulator*]", q(" ".join(sorted(MAC_ONLY_NAMES)))),
        ("EXCLUDED_SOURCE_FILE_NAMES[sdk=macosx*]", q(" ".join(sorted(IOS_ONLY_NAMES)))),
    ]
    if debug:
        settings.append(("ENABLE_DEBUG_DYLIB", "YES"))
    return settings

def test_settings(debug: bool) -> list:
    return [
        ("BUNDLE_LOADER", "\"$(TEST_HOST)\""),
        ("CODE_SIGN_IDENTITY", "\"-\""),
        ("CODE_SIGN_STYLE", "Manual"),
        ("CURRENT_PROJECT_VERSION", "1"),
        ("GENERATE_INFOPLIST_FILE", "YES"),
        ("LD_RUNPATH_SEARCH_PATHS", "(\"$(inherited)\", \"@executable_path/../Frameworks\", \"@loader_path/../Frameworks\")"),
        ("MARKETING_VERSION", "1.0"),
        ("PRODUCT_BUNDLE_IDENTIFIER", "local.whalesong.tests"),
        ("PRODUCT_NAME", "\"$(TARGET_NAME)\""),
        ("TEST_HOST", "\"$(BUILT_PRODUCTS_DIR)/WhaleSong.app/Contents/MacOS/WhaleSong\""),
    ]

def config_block(key: str, name: str, settings: list, base: str = ""):
    w(f"\t\t{key} /* {name} */ = {{")
    w("\t\t\tisa = XCBuildConfiguration;")
    if base:
        w(f"\t\t\tbaseConfigurationReference = {base};")
    w("\t\t\tbuildSettings = {")
    for k, v in settings:
        w(f"\t\t\t\t{q(k)} = {v};")
    w("\t\t\t};")
    w(f"\t\t\tname = {name};")
    w("\t\t};")

w("/* Begin XCBuildConfiguration section */")
config_block(uid("cfg:project:debug"), "Debug", project_settings(True))
config_block(uid("cfg:project:release"), "Release", project_settings(False))
config_block(uid("cfg:app:debug"), "Debug", app_settings(True))
config_block(uid("cfg:app:release"), "Release", app_settings(False))
config_block(uid("cfg:test:debug"), "Debug", test_settings(True))
config_block(uid("cfg:test:release"), "Release", test_settings(False))
w("/* End XCBuildConfiguration section */")
w("")

w("/* Begin XCConfigurationList section */")
def cfg_list(key: str, label: str, debug_key: str, release_key: str):
    w(f"\t\t{key} /* Build configuration list for {label} */ = {{")
    w("\t\t\tisa = XCConfigurationList;")
    w("\t\t\tbuildConfigurations = (")
    w(f"\t\t\t\t{debug_key} /* Debug */,")
    w(f"\t\t\t\t{release_key} /* Release */,")
    w("\t\t\t);")
    w("\t\t\tdefaultConfigurationIsVisible = 0;")
    w("\t\t\tdefaultConfigurationName = Release;")
    w("\t\t};")

cfg_list(project_cfg_list, "PBXProject \"WhaleSong\"", uid("cfg:project:debug"), uid("cfg:project:release"))
cfg_list(app_cfg_list, "PBXNativeTarget \"WhaleSong\"", uid("cfg:app:debug"), uid("cfg:app:release"))
cfg_list(test_cfg_list, "PBXNativeTarget \"WhaleSongTests\"", uid("cfg:test:debug"), uid("cfg:test:release"))
w("/* End XCConfigurationList section */")
w("")
w("\t};")
w(f"\trootObject = {project_key} /* Project object */;")
w("}")

proj_dir = ROOT / "WhaleSong.xcodeproj"
proj_dir.mkdir(exist_ok=True)
(proj_dir / "project.pbxproj").write_text("\n".join(lines) + "\n")

# workspace data
ws = proj_dir / "project.xcworkspace"
ws.mkdir(exist_ok=True)
(ws / "contents.xcworkspacedata").write_text('<?xml version="1.0" encoding="UTF-8"?>\n<Workspace\n   version = "1.0">\n   <FileRef\n      location = "self:">\n   </FileRef>\n</Workspace>\n')

# shared scheme
schemes = proj_dir / "xcshareddata" / "xcschemes"
schemes.mkdir(parents=True, exist_ok=True)
scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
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
               BlueprintIdentifier = "{app_target}"
               BuildableName = "WhaleSong.app"
               BlueprintName = "WhaleSong"
               ReferencedContainer = "container:WhaleSong.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
         <TestableReference
            skipped = "NO">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{test_target}"
               BuildableName = "WhaleSongTests.xctest"
               BlueprintName = "WhaleSongTests"
               ReferencedContainer = "container:WhaleSong.xcodeproj">
            </BuildableReference>
         </TestableReference>
      </Testables>
   </TestAction>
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
            BlueprintIdentifier = "{app_target}"
            BuildableName = "WhaleSong.app"
            BlueprintName = "WhaleSong"
            ReferencedContainer = "container:WhaleSong.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target}"
            BuildableName = "WhaleSong.app"
            BlueprintName = "WhaleSong"
            ReferencedContainer = "container:WhaleSong.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
'''
(schemes / "WhaleSong.xcscheme").write_text(scheme)
print("generated project for", len(APP_SWIFT), "app files and", len(TEST_SWIFT), "test files")
