#!/usr/bin/env python3
"""Generates KeepAwake.xcodeproj aligned with Package.swift and verifies it with plutil."""

import hashlib
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJ_DIR = ROOT / "KeepAwake.xcodeproj"
SCHEME_DIR = PROJ_DIR / "xcshareddata" / "xcschemes"


def oid(seed: str) -> str:
    return hashlib.sha1(seed.encode("utf-8")).hexdigest()[:24].upper()


def collect_swift(rel_dir: str) -> list[str]:
    base = ROOT / rel_dir
    return sorted(
        str(p.relative_to(ROOT)).replace("\\", "/")
        for p in base.rglob("*.swift")
        if p.is_file()
    )


def main() -> None:
    core_files = collect_swift("Sources/KeepAwakeCore")
    app_files = collect_swift("Sources/KeepAwakeApp")
    cli_files = collect_swift("Sources/keepawake-cli")
    watchdog_files = collect_swift("Sources/KeepAwakeWatchdog")
    test_files = collect_swift("Tests/KeepAwakeCoreTests")

    frameworks = ["IOKit", "CoreGraphics", "ServiceManagement", "Security"]

    file_refs: list[str] = []
    build_files: list[str] = []

    def add_file_ref(path: str, file_type: str, source_tree: str = '"<group>"') -> str:
        ref_id = oid(f"fileref:{path}")
        name = Path(path).name
        file_refs.append(
            f'\t\t{ref_id} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {file_type}; name = "{name}"; path = "{path}"; sourceTree = {source_tree}; }};'
        )
        return ref_id

    def add_build_file(target: str, path: str, ref_id: str, settings: str = "") -> str:
        bf_id = oid(f"buildfile:{target}:{path}")
        name = Path(path).name
        extra = f" settings = {{ {settings} }};" if settings else ""
        build_files.append(
            f"\t\t{bf_id} /* {name} in {target} */ = {{isa = PBXBuildFile; fileRef = {ref_id} /* {name} */;{extra} }};"
        )
        return bf_id

    # Products
    prod_core = oid("product:libKeepAwakeCore.a")
    prod_app = oid("product:KeepAwake.app")
    prod_cli = oid("product:keepawake-cli")
    prod_wd = oid("product:KeepAwakeWatchdog")
    prod_tests = oid("product:KeepAwakeCoreTests.xctest")

    file_refs.extend([
        f'\t\t{prod_core} /* libKeepAwakeCore.a */ = {{isa = PBXFileReference; explicitFileType = archive.ar; includeInIndex = 0; path = libKeepAwakeCore.a; sourceTree = BUILT_PRODUCTS_DIR; }};',
        f'\t\t{prod_app} /* KeepAwake.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = KeepAwake.app; sourceTree = BUILT_PRODUCTS_DIR; }};',
        f'\t\t{prod_cli} /* keepawake-cli */ = {{isa = PBXFileReference; explicitFileType = "compiled.mach-o.executable"; includeInIndex = 0; path = "keepawake-cli"; sourceTree = BUILT_PRODUCTS_DIR; }};',
        f'\t\t{prod_wd} /* KeepAwakeWatchdog */ = {{isa = PBXFileReference; explicitFileType = "compiled.mach-o.executable"; includeInIndex = 0; path = KeepAwakeWatchdog; sourceTree = BUILT_PRODUCTS_DIR; }};',
        f'\t\t{prod_tests} /* KeepAwakeCoreTests.xctest */ = {{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = KeepAwakeCoreTests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }};',
    ])

    # Source & Resource file references
    core_refs = [(p, add_file_ref(p, "sourcecode.swift")) for p in core_files]
    app_refs = [(p, add_file_ref(p, "sourcecode.swift")) for p in app_files]
    cli_refs = [(p, add_file_ref(p, "sourcecode.swift")) for p in cli_files]
    wd_refs = [(p, add_file_ref(p, "sourcecode.swift")) for p in watchdog_files]
    test_refs = [(p, add_file_ref(p, "sourcecode.swift")) for p in test_files]

    plist_ref = add_file_ref("Resources/Info.plist", "text.plist.xml")
    icon_ref = add_file_ref("Resources/AppIcon.icns", "image.icns")
    fw_refs = [
        (fw, add_file_ref(f"System/Library/Frameworks/{fw}.framework", "wrapper.framework", "SDKROOT"))
        for fw in frameworks
    ]

    # Build files per target
    core_src_bfs = [add_build_file("KeepAwakeCore", p, r) for p, r in core_refs]
    app_src_bfs = [add_build_file("KeepAwakeApp", p, r) for p, r in app_refs]
    cli_src_bfs = [add_build_file("keepawake-cli", p, r) for p, r in cli_refs]
    wd_src_bfs = [add_build_file("KeepAwakeWatchdog", p, r) for p, r in wd_refs]
    test_src_bfs = [add_build_file("KeepAwakeCoreTests", p, r) for p, r in test_refs]

    app_icon_bf = add_build_file("KeepAwakeApp:Resources", "Resources/AppIcon.icns", icon_ref)
    app_copy_cli_bf = add_build_file("KeepAwakeApp:Helpers", "keepawake-cli", prod_cli, "ATTRIBUTES = (CodeSignOnCopy, );")
    app_copy_wd_bf = add_build_file("KeepAwakeApp:Helpers", "KeepAwakeWatchdog", prod_wd, "ATTRIBUTES = (CodeSignOnCopy, );")

    core_fw_bfs = [add_build_file("KeepAwakeCore:FW", fw, r) for fw, r in fw_refs]
    app_link_core_bf = add_build_file("KeepAwakeApp:Link", "libKeepAwakeCore.a", prod_core)
    app_fw_bfs = [add_build_file("KeepAwakeApp:FW", fw, r) for fw, r in fw_refs]
    cli_link_core_bf = add_build_file("keepawake-cli:Link", "libKeepAwakeCore.a", prod_core)
    cli_fw_bfs = [add_build_file("keepawake-cli:FW", fw, r) for fw, r in fw_refs]
    wd_iokit_bf = add_build_file("KeepAwakeWatchdog:FW", "IOKit", fw_refs[0][1])
    test_link_core_bf = add_build_file("KeepAwakeCoreTests:Link", "libKeepAwakeCore.a", prod_core)
    test_fw_bfs = [add_build_file("KeepAwakeCoreTests:FW", fw, r) for fw, r in fw_refs]

    # Target & phase IDs
    t_core = oid("target:KeepAwakeCore")
    t_app = oid("target:KeepAwakeApp")
    t_cli = oid("target:keepawake-cli")
    t_wd = oid("target:KeepAwakeWatchdog")
    t_tests = oid("target:KeepAwakeCoreTests")

    p_core_src = oid("phase:core:src")
    p_core_fw = oid("phase:core:fw")
    p_app_src = oid("phase:app:src")
    p_app_fw = oid("phase:app:fw")
    p_app_res = oid("phase:app:res")
    p_app_helpers = oid("phase:app:helpers")
    p_cli_src = oid("phase:cli:src")
    p_cli_fw = oid("phase:cli:fw")
    p_wd_src = oid("phase:wd:src")
    p_wd_fw = oid("phase:wd:fw")
    p_test_src = oid("phase:test:src")
    p_test_fw = oid("phase:test:fw")

    project_id = oid("project:KeepAwake")
    g_root = oid("group:root")
    g_core = oid("group:KeepAwakeCore")
    g_app = oid("group:KeepAwakeApp")
    g_cli = oid("group:keepawake-cli")
    g_wd = oid("group:KeepAwakeWatchdog")
    g_tests = oid("group:KeepAwakeCoreTests")
    g_res = oid("group:Resources")
    g_fw = oid("group:Frameworks")
    g_prod = oid("group:Products")

    def dep_pair(consumer: str, dep_target: str, dep_name: str) -> tuple[str, str, str]:
        proxy_id = oid(f"proxy:{consumer}:{dep_name}")
        dep_id = oid(f"dep:{consumer}:{dep_name}")
        proxy_entry = (
            f"\t\t{proxy_id} /* PBXContainerItemProxy */ = {{\n"
            f"\t\t\tisa = PBXContainerItemProxy;\n"
            f"\t\t\tcontainerPortal = {project_id} /* Project object */;\n"
            f"\t\t\tproxyType = 1;\n"
            f"\t\t\tremoteGlobalIDString = {dep_target};\n"
            f'\t\t\tremoteInfo = "{dep_name}";\n'
            f"\t\t}};"
        )
        dep_entry = (
            f"\t\t{dep_id} /* PBXTargetDependency */ = {{\n"
            f"\t\t\tisa = PBXTargetDependency;\n"
            f"\t\t\ttarget = {dep_target} /* {dep_name} */;\n"
            f"\t\t\ttargetProxy = {proxy_id} /* PBXContainerItemProxy */;\n"
            f"\t\t}};"
        )
        return dep_id, proxy_entry, dep_entry

    proxies: list[str] = []
    deps: list[str] = []
    app_dep_ids: list[str] = []
    for name, tid in [("KeepAwakeCore", t_core), ("keepawake-cli", t_cli), ("KeepAwakeWatchdog", t_wd)]:
        d, p, e = dep_pair("KeepAwakeApp", tid, name)
        app_dep_ids.append(d)
        proxies.append(p)
        deps.append(e)

    cli_dep_core, p, e = dep_pair("keepawake-cli", t_core, "KeepAwakeCore")
    proxies.append(p)
    deps.append(e)
    test_dep_core, p, e = dep_pair("KeepAwakeCoreTests", t_core, "KeepAwakeCore")
    proxies.append(p)
    deps.append(e)

    # Configurations
    def cfg_block(owner: str, name: str, settings: dict[str, str]) -> str:
        cid = oid(f"cfg:{owner}:{name}")
        lines = [f"\t\t\t\t{k} = {v};" for k, v in settings.items()]
        return (
            f"\t\t{cid} /* {name} */ = {{\n"
            f"\t\t\tisa = XCBuildConfiguration;\n"
            f"\t\t\tbuildSettings = {{\n"
            + "\n".join(lines)
            + "\n\t\t\t};\n"
            f"\t\t\tname = {name};\n"
            f"\t\t}};"
        )

    def cfg_list(owner: str) -> tuple[str, str]:
        lid = oid(f"cfglist:{owner}")
        d_id = oid(f"cfg:{owner}:Debug")
        r_id = oid(f"cfg:{owner}:Release")
        entry = (
            f"\t\t{lid} /* Build configuration list for {owner} */ = {{\n"
            f"\t\t\tisa = XCConfigurationList;\n"
            f"\t\t\tbuildConfigurations = (\n"
            f"\t\t\t\t{d_id} /* Debug */,\n"
            f"\t\t\t\t{r_id} /* Release */,\n"
            f"\t\t\t);\n"
            f"\t\t\tdefaultConfigurationIsVisible = 0;\n"
            f"\t\t\tdefaultConfigurationName = Release;\n"
            f"\t\t}};"
        )
        return lid, entry

    common_proj = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "CLANG_ENABLE_MODULES": "YES",
        "COMBINE_HIDPI_IMAGES": "YES",
        "CURRENT_PROJECT_VERSION": "1",
        "ENABLE_HARDENED_RUNTIME": "YES",
        "MACOSX_DEPLOYMENT_TARGET": "14.0",
        "MARKETING_VERSION": "1.0.0",
        "SDKROOT": "macosx",
        "SWIFT_STRICT_CONCURRENCY": "complete",
        "SWIFT_VERSION": "6.0",
    }

    configs: list[str] = [
        cfg_block("Project", "Debug", {**common_proj, "DEBUG_INFORMATION_FORMAT": "dwarf", "GCC_OPTIMIZATION_LEVEL": "0", "SWIFT_OPTIMIZATION_LEVEL": '"-Onone"'}),
        cfg_block("Project", "Release", {**common_proj, "DEBUG_INFORMATION_FORMAT": '"dwarf-with-dsym"', "SWIFT_OPTIMIZATION_LEVEL": '"-O"'}),
    ]

    target_settings = {
        "KeepAwakeCore": {
            "PRODUCT_NAME": '"$(TARGET_NAME)"',
            "SKIP_INSTALL": "YES",
        },
        "KeepAwakeApp": {
            "CODE_SIGN_IDENTITY": '"-"',
            "CODE_SIGN_STYLE": "Manual",
            "INFOPLIST_FILE": '"Resources/Info.plist"',
            "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/../Frameworks"',
            "PRODUCT_BUNDLE_IDENTIFIER": '"com.keepawake.app"',
            "PRODUCT_NAME": '"KeepAwake"',
            "EXECUTABLE_NAME": '"KeepAwakeApp"',
        },
        "keepawake-cli": {
            "CODE_SIGN_IDENTITY": '"-"',
            "CODE_SIGN_STYLE": "Manual",
            "PRODUCT_BUNDLE_IDENTIFIER": '"com.keepawake.cli"',
            "PRODUCT_NAME": '"keepawake-cli"',
        },
        "KeepAwakeWatchdog": {
            "CODE_SIGN_IDENTITY": '"-"',
            "CODE_SIGN_STYLE": "Manual",
            "PRODUCT_BUNDLE_IDENTIFIER": '"com.keepawake.watchdog"',
            "PRODUCT_NAME": '"KeepAwakeWatchdog"',
        },
        "KeepAwakeCoreTests": {
            "GENERATE_INFOPLIST_FILE": "YES",
            "PRODUCT_BUNDLE_IDENTIFIER": '"com.keepawake.tests"',
            "PRODUCT_NAME": '"$(TARGET_NAME)"',
            "SWIFT_EMIT_LOC_STRINGS": "NO",
        },
    }

    cfg_lists: list[str] = []
    proj_cl_id, proj_cl = cfg_list("Project")
    cfg_lists.append(proj_cl)
    target_cl_ids: dict[str, str] = {}
    for tname, tset in target_settings.items():
        configs.append(cfg_block(tname, "Debug", tset))
        configs.append(cfg_block(tname, "Release", tset))
        lid, entry = cfg_list(tname)
        target_cl_ids[tname] = lid
        cfg_lists.append(entry)

    def fmt_list(items: list[str]) -> str:
        return "\n".join(f"\t\t\t\t{i}," for i in items)

    pbx = f"""// !$*UTF8*$!
{{
\tarchiveVersion = 1;
\tclasses = {{
\t}};
\tobjectVersion = 56;
\tobjects = {{

/* Begin PBXBuildFile section */
{chr(10).join(build_files)}
/* End PBXBuildFile section */

/* Begin PBXContainerItemProxy section */
{chr(10).join(proxies)}
/* End PBXContainerItemProxy section */

/* Begin PBXCopyFilesBuildPhase section */
\t\t{p_app_helpers} /* Copy Helpers */ = {{
\t\t\tisa = PBXCopyFilesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tdstPath = Contents/Helpers;
\t\t\tdstSubfolderSpec = 1;
\t\t\tfiles = (
{fmt_list([app_copy_cli_bf, app_copy_wd_bf])}
\t\t\t);
\t\t\tname = "Copy Helpers";
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXCopyFilesBuildPhase section */

/* Begin PBXFileReference section */
{chr(10).join(file_refs)}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
\t\t{p_core_fw} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{fmt_list(core_fw_bfs)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{p_app_fw} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{fmt_list([app_link_core_bf] + app_fw_bfs)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{p_cli_fw} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{fmt_list([cli_link_core_bf] + cli_fw_bfs)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{p_wd_fw} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{fmt_list([wd_iokit_bf])}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{p_test_fw} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{fmt_list([test_link_core_bf] + test_fw_bfs)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
\t\t{g_root} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{g_core} /* KeepAwakeCore */,
\t\t\t\t{g_app} /* KeepAwakeApp */,
\t\t\t\t{g_cli} /* keepawake-cli */,
\t\t\t\t{g_wd} /* KeepAwakeWatchdog */,
\t\t\t\t{g_tests} /* KeepAwakeCoreTests */,
\t\t\t\t{g_res} /* Resources */,
\t\t\t\t{g_fw} /* Frameworks */,
\t\t\t\t{g_prod} /* Products */,
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{g_core} /* KeepAwakeCore */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{fmt_list([r for _, r in core_refs])}
\t\t\t);
\t\t\tname = KeepAwakeCore;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{g_app} /* KeepAwakeApp */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{fmt_list([r for _, r in app_refs])}
\t\t\t);
\t\t\tname = KeepAwakeApp;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{g_cli} /* keepawake-cli */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{fmt_list([r for _, r in cli_refs])}
\t\t\t);
\t\t\tname = "keepawake-cli";
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{g_wd} /* KeepAwakeWatchdog */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{fmt_list([r for _, r in wd_refs])}
\t\t\t);
\t\t\tname = KeepAwakeWatchdog;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{g_tests} /* KeepAwakeCoreTests */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{fmt_list([r for _, r in test_refs])}
\t\t\t);
\t\t\tname = KeepAwakeCoreTests;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{g_res} /* Resources */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{plist_ref},
\t\t\t\t{icon_ref},
\t\t\t);
\t\t\tname = Resources;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{g_fw} /* Frameworks */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{fmt_list([r for _, r in fw_refs])}
\t\t\t);
\t\t\tname = Frameworks;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{g_prod} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{prod_core},
\t\t\t\t{prod_app},
\t\t\t\t{prod_cli},
\t\t\t\t{prod_wd},
\t\t\t\t{prod_tests},
\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
\t\t{t_core} /* KeepAwakeCore */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {target_cl_ids["KeepAwakeCore"]};
\t\t\tbuildPhases = (
\t\t\t\t{p_core_src} /* Sources */,
\t\t\t\t{p_core_fw} /* Frameworks */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = KeepAwakeCore;
\t\t\tproductName = KeepAwakeCore;
\t\t\tproductReference = {prod_core} /* libKeepAwakeCore.a */;
\t\t\tproductType = "com.apple.product-type.library.static";
\t\t}};
\t\t{t_app} /* KeepAwakeApp */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {target_cl_ids["KeepAwakeApp"]};
\t\t\tbuildPhases = (
\t\t\t\t{p_app_src} /* Sources */,
\t\t\t\t{p_app_fw} /* Frameworks */,
\t\t\t\t{p_app_res} /* Resources */,
\t\t\t\t{p_app_helpers} /* Copy Helpers */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
{fmt_list(app_dep_ids)}
\t\t\t);
\t\t\tname = KeepAwakeApp;
\t\t\tproductName = KeepAwake;
\t\t\tproductReference = {prod_app} /* KeepAwake.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
\t\t{t_cli} /* keepawake-cli */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {target_cl_ids["keepawake-cli"]};
\t\t\tbuildPhases = (
\t\t\t\t{p_cli_src} /* Sources */,
\t\t\t\t{p_cli_fw} /* Frameworks */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t\t{cli_dep_core},
\t\t\t);
\t\t\tname = "keepawake-cli";
\t\t\tproductName = "keepawake-cli";
\t\t\tproductReference = {prod_cli} /* keepawake-cli */;
\t\t\tproductType = "com.apple.product-type.tool";
\t\t}};
\t\t{t_wd} /* KeepAwakeWatchdog */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {target_cl_ids["KeepAwakeWatchdog"]};
\t\t\tbuildPhases = (
\t\t\t\t{p_wd_src} /* Sources */,
\t\t\t\t{p_wd_fw} /* Frameworks */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = KeepAwakeWatchdog;
\t\t\tproductName = KeepAwakeWatchdog;
\t\t\tproductReference = {prod_wd} /* KeepAwakeWatchdog */;
\t\t\tproductType = "com.apple.product-type.tool";
\t\t}};
\t\t{t_tests} /* KeepAwakeCoreTests */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {target_cl_ids["KeepAwakeCoreTests"]};
\t\t\tbuildPhases = (
\t\t\t\t{p_test_src} /* Sources */,
\t\t\t\t{p_test_fw} /* Frameworks */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t\t{test_dep_core},
\t\t\t);
\t\t\tname = KeepAwakeCoreTests;
\t\t\tproductName = KeepAwakeCoreTests;
\t\t\tproductReference = {prod_tests} /* KeepAwakeCoreTests.xctest */;
\t\t\tproductType = "com.apple.product-type.bundle.unit-test";
\t\t}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{project_id} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1600;
\t\t\t\tLastUpgradeCheck = 1600;
\t\t\t}};
\t\t\tbuildConfigurationList = {proj_cl_id};
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = en;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\ten,
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = {g_root};
\t\t\tproductRefGroup = {g_prod} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{t_core} /* KeepAwakeCore */,
\t\t\t\t{t_app} /* KeepAwakeApp */,
\t\t\t\t{t_cli} /* keepawake-cli */,
\t\t\t\t{t_wd} /* KeepAwakeWatchdog */,
\t\t\t\t{t_tests} /* KeepAwakeCoreTests */,
\t\t\t);
\t\t}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
\t\t{p_app_res} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{app_icon_bf},
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
\t\t{p_core_src} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{fmt_list(core_src_bfs)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{p_app_src} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{fmt_list(app_src_bfs)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{p_cli_src} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{fmt_list(cli_src_bfs)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{p_wd_src} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{fmt_list(wd_src_bfs)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{p_test_src} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{fmt_list(test_src_bfs)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXSourcesBuildPhase section */

/* Begin PBXTargetDependency section */
{chr(10).join(deps)}
/* End PBXTargetDependency section */

/* Begin XCBuildConfiguration section */
{chr(10).join(configs)}
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
{chr(10).join(cfg_lists)}
/* End XCConfigurationList section */
\t}};
\trootObject = {project_id} /* Project object */;
}}
"""

    scheme = f"""<?xml version="1.0" encoding="UTF-8"?>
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
               BlueprintIdentifier = "{t_app}"
               BuildableName = "KeepAwake.app"
               BlueprintName = "KeepAwakeApp"
               ReferencedContainer = "container:KeepAwake.xcodeproj">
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
               BlueprintIdentifier = "{t_tests}"
               BuildableName = "KeepAwakeCoreTests.xctest"
               BlueprintName = "KeepAwakeCoreTests"
               ReferencedContainer = "container:KeepAwake.xcodeproj">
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
            BlueprintIdentifier = "{t_app}"
            BuildableName = "KeepAwake.app"
            BlueprintName = "KeepAwakeApp"
            ReferencedContainer = "container:KeepAwake.xcodeproj">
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
            BlueprintIdentifier = "{t_app}"
            BuildableName = "KeepAwake.app"
            BlueprintName = "KeepAwakeApp"
            ReferencedContainer = "container:KeepAwake.xcodeproj">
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
"""

    SCHEME_DIR.mkdir(parents=True, exist_ok=True)
    (PROJ_DIR / "project.pbxproj").write_text(pbx, encoding="utf-8")
    (SCHEME_DIR / "KeepAwakeApp.xcscheme").write_text(scheme, encoding="utf-8")
    print(f"Generated {PROJ_DIR / 'project.pbxproj'} and KeepAwakeApp.xcscheme")


if __name__ == "__main__":
    main()
