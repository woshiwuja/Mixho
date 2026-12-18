const std = @import("std");

// Although this function looks imperative, it does not perform the build
// directly and instead it mutates the build graph (`b`) that will be then
// executed by an external runner. The functions in `std.Build` implement a DSL
// for defining build steps and express dependencies between them, allowing the
// build runner to parallelize the build automatically (and the cache system to
// know when a step doesn't need to be re-run).
pub fn build(b: *std.Build) void {
    // Standard target options allow the person running `zig build` to choose
    // what target to build for. Here we do not override the defaults, which
    // means any target is allowed, and the default is native. Other options
    // for restricting supported target set are available.
    const target = b.standardTargetOptions(.{});
    // Standard optimization options allow the person running `zig build` to select
    // between Debug, ReleaseSafe, ReleaseFast, and ReleaseSmall. Here we do not
    // set a preferred release mode, allowing the user to decide how to optimize.
    const optimize = b.standardOptimizeOption(.{});
    // It's also possible to define more custom flags to toggle optional features
    // of this build script using `b.option()`. All defined flags (including
    // target and optimize options) will be listed when running `zig build --help`
    // in this directory.

    // This creates a module, which represents a collection of source files alongside
    // some compilation options, such as optimization mode and linked system libraries.
    // Zig modules are the preferred way of making Zig code available to consumers.
    // addModule defines a module that we intend to make available for importing
    // to our consumers. We must give it a name because a Zig package can expose
    // multiple modules and consumers will need to be able to specify which
    // module they want to access.
    // Vulkan SDK unpacked in ../Kuru: headers via translate-c, loader linked from the SDK.
    // ponytail: SDK version hardcoded, bump the path when the SDK in Kuru changes.
    const vk_sdk = "../Kuru/vulkansdk-linux-x86_64-1.4.357.1/1.4.357.1/x86_64";
    const is_windows = target.result.os.tag == .windows;

    const vk_root: std.Build.LazyPath = if (is_windows)
        .{ .cwd_relative = b.graph.environ_map.get("VULKAN_SDK") orelse @panic("VULKAN_SDK non impostata") }
    else
        b.path(vk_sdk);
    const sdl_prefix = addSdl(b);
    // Un solo translate-c per Vulkan + SDL (incluso SDL_vulkan.h): i tipi Vk* restano gli stessi tra i due.
    const c = b.addTranslateC(.{
        .root_source_file = b.path("src/c.h"),
        .target = target,
        .optimize = optimize,
    });
    c.addIncludePath(vk_root.path(b, if (is_windows) "Include" else "include"));
    c.addIncludePath(sdl_prefix.path(b, "include"));
    // cimgui include "./imgui/..." ma zig fetch non scarica i submodule: si ricompone l'albero cimgui + imgui/
    const cimgui_tree = b.addWriteFiles();
    _ = cimgui_tree.addCopyDirectory(b.dependency("cimgui", .{}).path(""), "", .{});
    _ = cimgui_tree.addCopyDirectory(b.dependency("imgui", .{}).path(""), "imgui", .{});
    const cimgui = cimgui_tree.getDirectory();
    c.addIncludePath(cimgui);
    const c_mod = c.createModule();
    // ImGui + backend SDL3/Vulkan compilati in C++; IMGUI_IMPL_API=extern "C" espone i backend con i nomi dichiarati in cimgui_impl.h
    c_mod.link_libcpp = true;
    c_mod.addIncludePath(cimgui);
    c_mod.addIncludePath(cimgui.path(b, "imgui"));
    c_mod.addIncludePath(cimgui.path(b, "imgui/backends"));
    c_mod.addIncludePath(vk_root.path(b, if (is_windows) "Include" else "include"));
    c_mod.addIncludePath(sdl_prefix.path(b, "include"));
    c_mod.addCSourceFiles(.{
        .root = cimgui,
        .files = &.{
            "cimgui.cpp",
            "cimgui_impl.cpp",
            "imgui/imgui.cpp",
            "imgui/imgui_draw.cpp",
            "imgui/imgui_tables.cpp",
            "imgui/imgui_widgets.cpp",
            "imgui/imgui_demo.cpp",
            "imgui/backends/imgui_impl_sdl3.cpp",
            "imgui/backends/imgui_impl_vulkan.cpp",
        },
        .flags = &.{ "-DIMGUI_IMPL_API=extern \"C\"", "-DCIMGUI_USE_SDL3", "-DCIMGUI_USE_VULKAN", "-DIMGUI_DISABLE_OBSOLETE_FUNCTIONS" },
    });
    c_mod.addCSourceFile(.{ .file = b.path("src/imgui_io.c"), .flags = &.{"-DIMGUI_DISABLE_OBSOLETE_FUNCTIONS"} });
    const vk_lib = vk_root.path(b, if (is_windows) "Lib" else "lib/VulkanLoader/lib");
    c_mod.addLibraryPath(vk_lib);
    if (!is_windows) c_mod.addRPath(vk_lib);
    c_mod.linkSystemLibrary(if (is_windows) "vulkan-1" else "vulkan", .{});
    c_mod.addLibraryPath(sdl_prefix.path(b, "lib"));
    c_mod.linkSystemLibrary("SDL3", .{});
    if (is_windows) {
        b.getInstallStep().dependOn(&b.addInstallBinFile(sdl_prefix.path(b, "bin/SDL3.dll"), "SDL3.dll").step);
    } else {
        c_mod.addRPath(sdl_prefix.path(b, "lib"));
    }
    const assimp_mod = addAssimp(b, target, optimize);
    const jolt_mod = addJolt(b, target, optimize);

    // ponytail: stesso modulo sotto tre nomi, così @import("vulkan"), @import("sdl") e @import("imgui") restano separati nel codice
    const vulkan = c_mod;
    const sdl = c_mod;
    const imgui = c_mod;

    const zalgebra = b.dependency("zalgebra", .{ .target = target, .optimize = optimize }).module("zalgebra");

    const mod = b.addModule("Mixho", .{
        // The root source file is the "entry point" of this module. Users of
        // this module will only be able to access public declarations contained
        // in this file, which means that if you have declarations that you
        // intend to expose to consumers that were defined in other files part
        // of this module, you will have to make sure to re-export them from
        // the root file.
        .root_source_file = b.path("src/root.zig"),
        // Later on we'll use this module as the root module of a test executable
        // which requires us to specify a target.
        .target = target,
        .imports = &.{
            .{ .name = "vulkan", .module = vulkan },
            .{ .name = "sdl", .module = sdl },
            .{ .name = "imgui", .module = imgui },
            .{ .name = "zalgebra", .module = zalgebra },
            .{ .name = "assimp", .module = assimp_mod },
            .{ .name = "jolt", .module = jolt_mod },
        },
    });

    // Here we define an executable. An executable needs to have a root module
    // which needs to expose a `main` function. While we could add a main function
    // to the module defined above, it's sometimes preferable to split business
    // logic and the CLI into two separate modules.
    //
    // If your goal is to create a Zig library for others to use, consider if
    // it might benefit from also exposing a CLI tool. A parser library for a
    // data serialization format could also bundle a CLI syntax checker, for example.
    //
    // If instead your goal is to create an executable, consider if users might
    // be interested in also being able to embed the core functionality of your
    // program in their own executable in order to avoid the overhead involved in
    // subprocessing your CLI tool.
    //
    // If neither case applies to you, feel free to delete the declaration you
    // don't need and to put everything under a single module.
    const exe = b.addExecutable(.{
        .name = "Mixho",
        .use_lld = false,
        .use_llvm = false,
        .root_module = b.createModule(.{
            // b.createModule defines a new module just like b.addModule but,
            // unlike b.addModule, it does not expose the module to consumers of
            // this package, which is why in this case we don't have to give it a name.
            .root_source_file = b.path("src/main.zig"),
            // Target and optimization levels must be explicitly wired in when
            // defining an executable or library (in the root module), and you
            // can also hardcode a specific target for an executable or library
            // definition if desireable (e.g. firmware for embedded devices).
            .target = target,
            .optimize = optimize,
            // List of modules available for import in source files part of the
            // root module.
            .imports = &.{
                // Here "Mixho" is the name you will use in your source code to
                // import this module (e.g. `@import("Mixho")`). The name is
                // repeated because you are allowed to rename your imports, which
                // can be extremely useful in case of collisions (which can happen
                // importing modules from different packages).
                .{ .name = "Mixho", .module = mod },
                .{ .name = "zalgebra", .module = zalgebra },
                .{ .name = "vulkan", .module = vulkan },
                .{ .name = "sdl", .module = sdl },
                .{ .name = "imgui", .module = imgui },
            },
        }),
    });

    // This declares intent for the executable to be installed into the
    // install prefix when running `zig build` (i.e. when executing the default
    // step). By default the install prefix is `zig-out/` but can be overridden
    // by passing `--prefix` or `-p`.
    b.installArtifact(exe);

    // Slang -> SPIR-V con lo slangc dell'SDK, installati in zig-out/shaders/<nome>.spv
    const slangc = vk_root.path(b, if (is_windows) "Bin/slangc.exe" else "bin/slangc");
    const shaders_step = b.step("shaders", "Compile Slang shaders to SPIR-V");
    // Ogni .slang in assets/shaders; la scansione non è tracciata dalla cache della configurazione
    b.graph.poisonCache();
    const io = b.graph.io;
    var shader_dir = b.root.openDir(io, "assets/shaders", .{ .iterate = true }) catch |err|
        std.debug.panic("assets/shaders: {t}", .{err});
    defer shader_dir.close(io);
    var it = shader_dir.iterate();
    while (it.next(io) catch |err| std.debug.panic("assets/shaders: {t}", .{err})) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".slang")) continue;
        const name = b.dupe(entry.name[0 .. entry.name.len - ".slang".len]);
        const cmd = b.addRunFile(slangc);
        cmd.addFileArg(b.path(b.fmt("assets/shaders/{s}", .{entry.name})));
        cmd.addArgs(&.{ "-target", "spirv", "-profile", "spirv_1_4", "-emit-spirv-directly", "-fvk-use-entrypoint-name", "-o" });
        const spv = cmd.addOutputFileArg(b.fmt("{s}.spv", .{name}));
        const install = b.addInstallFile(spv, b.fmt("shaders/{s}.spv", .{name}));
        shaders_step.dependOn(&install.step);
        b.getInstallStep().dependOn(&install.step);
    }

    const blender = b.option([]const u8, "blender", "Eseguibile di Blender per esportare i .blend in glTF") orelse "blender-5.3.1-linux-x64/blender";
    const models_step = b.step("models", "Export .blend models to glTF binary");
    var model_dir = b.root.openDir(io, "assets/models", .{ .iterate = true }) catch |err|
        std.debug.panic("assets/models: {t}", .{err});
    defer model_dir.close(io);
    var model_it = model_dir.iterate();
    while (model_it.next(io) catch |err| std.debug.panic("assets/models: {t}", .{err})) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".blend")) {
            continue;
        }
        const name = b.dupe(entry.name[0 .. entry.name.len - ".blend".len]);
        const cmd = b.addSystemCommand(&.{blender});
        cmd.addArg("--background");
        cmd.addFileArg(b.path(b.fmt("assets/models/{s}", .{entry.name})));
        cmd.addArgs(&.{ "--python-expr", "import bpy, sys; bpy.ops.export_scene.gltf(filepath=sys.argv[-1], export_format='GLB', export_apply=True)", "--" });
        const glb = cmd.addOutputFileArg(b.fmt("{s}.glb", .{name}));
        _ = cmd.captureStdOut(.{});
        const install = b.addInstallFile(glb, b.fmt("models/{s}.glb", .{name}));
        models_step.dependOn(&install.step);
        b.getInstallStep().dependOn(&install.step);
    }

    // ZLS build-on-save runs this step: compiles without emitting a binary, errors show in the editor.
    const exe_check = b.addExecutable(.{ .name = "Mixho", .root_module = exe.root_module });
    b.step("check", "Check if Mixho compiles").dependOn(&exe_check.step);

    // This creates a top level step. Top level steps have a name and can be
    // invoked by name when running `zig build` (e.g. `zig build run`).
    // This will evaluate the `run` step rather than the default step.
    // For a top level step to actually do something, it must depend on other
    // steps (e.g. a Run step, as we will see in a moment).
    const run_step = b.step("run", "Run the app");

    // This creates a RunArtifact step in the build graph. A RunArtifact step
    // invokes an executable compiled by Zig. Steps will only be executed by the
    // runner if invoked directly by the user (in the case of top level steps)
    // or if another step depends on it, so it's up to you to define when and
    // how this Run step will be executed. In our case we want to run it when
    // the user runs `zig build run`, so we create a dependency link.
    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);

    // By making the run step depend on the default step, it will be run from the
    // installation directory rather than directly from within the cache directory.
    run_cmd.step.dependOn(b.getInstallStep());

    // This allows the user to pass arguments to the application in the build
    // command itself, like this: `zig build run -- arg1 arg2 etc`
    run_cmd.addPassthruArgs();

    // Creates an executable that will run `test` blocks from the provided module.
    // Here `mod` needs to define a target, which is why earlier we made sure to
    // set the releative field.
    const mod_tests = b.addTest(.{
        .root_module = mod,
    });

    // A run step that will run the test executable.
    const run_mod_tests = b.addRunArtifact(mod_tests);

    // Creates an executable that will run `test` blocks from the executable's
    // root module. Note that test executables only test one module at a time,
    // hence why we have to create two separate ones.
    const exe_tests = b.addTest(.{
        .root_module = exe.root_module,
    });

    // A run step that will run the second test executable.
    const run_exe_tests = b.addRunArtifact(exe_tests);

    // A top level step for running all tests. dependOn can be called multiple
    // times and since the two run steps do not depend on one another, this will
    // make the two of them run in parallel.
    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_mod_tests.step);
    test_step.dependOn(&run_exe_tests.step);

    // Just like flags, top level steps are also listed in the `--help` menu.
    //
    // The Zig build system is entirely implemented in userland, which means
    // that it cannot hook into private compiler APIs. All compilation work
    // orchestrated by the build system will result in other Zig compiler
    // subcommands being invoked with the right flags defined. You can observe
    // these invocations when one fails (or you pass a flag to increase
    // verbosity) to validate assumptions and diagnose problems.
    //
    // Lastly, the Zig build system is relatively simple and self-contained,
    // and reading its source code will allow you to master it.
}

fn addAssimp(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const dep = b.dependency("assimp", .{});
    const generated = b.addWriteFiles();
    _ = generated.addCopyFile(dep.path("contrib/zlib/zconf.h.included"), "zconf.h");
    _ = generated.add("assimp/revision.h",
        \\#ifndef ASSIMP_REVISION_H_INC
        \\#define ASSIMP_REVISION_H_INC
        \\#define GitVersion 0x0
        \\#define GitBranch "v6.0.6"
        \\#define VER_MAJOR 6
        \\#define VER_MINOR 0
        \\#define VER_PATCH 6
        \\#define VER_BUILD 0
        \\#endif
        \\
    );
    const config = b.addConfigHeader(.{
        .style = .{ .cmake = dep.path("include/assimp/config.h.in") },
        .include_path = "assimp/config.h",
    }, .{ .ASSIMP_DOUBLE_PRECISION = null });

    const translate = b.addTranslateC(.{
        .root_source_file = b.path("src/assimp.h"),
        .target = target,
        .optimize = optimize,
    });
    translate.addConfigHeader(config);
    translate.addIncludePath(dep.path("include"));
    translate.addIncludePath(dep.path("contrib/stb"));
    const mod = translate.createModule();
    mod.link_libcpp = true;
    mod.addConfigHeader(config);
    for ([_][]const u8{ "include", "code", ".", "contrib", "contrib/rapidjson/include", "contrib/unzip", "contrib/zlib", "contrib/utf8cpp/source", "contrib/pugixml/src", "contrib/stb" }) |dir| {
        mod.addIncludePath(dep.path(dir));
    }
    mod.addIncludePath(generated.getDirectory());

    const importers = [_][]const u8{
        "3DS",     "3D",   "3MF",     "AC",  "AMF", "ASE",      "ASSBIN", "B3D",     "BLEND", "BVH",
        "C4D",     "COB",  "COLLADA", "CSM", "DXF", "FBX",      "GLTF1",  "HMP",     "IFC",   "IQM",
        "IRRMESH", "IRR",  "LWO",     "LWS", "M3D", "MD2",      "MD3",    "MD5",     "MDC",   "MDL",
        "MMD",     "MS3D", "NDO",     "NFF", "OBJ", "OFF",      "OGRE",   "OPENGEX", "PLY",   "Q3BSP",
        "Q3D",     "RAW",  "SIB",     "SMD", "STL", "TERRAGEN", "USD",    "X3D",     "XGL",   "X",
    };
    var flags: std.ArrayList([]const u8) = .empty;
    flags.appendSlice(b.allocator, &.{
        "-std=c++17",
        "-fno-sanitize=undefined",
        "-DASSIMP_BUILD_NO_EXPORT",
        "-DRAPIDJSON_HAS_STDSTRING=1",
        "-DRAPIDJSON_NOMEMBERITERATORCLASS",
    }) catch @panic("OOM");
    for (importers) |name| {
        flags.append(b.allocator, b.fmt("-DASSIMP_BUILD_NO_{s}_IMPORTER", .{name})) catch @panic("OOM");
    }
    mod.addCSourceFiles(.{
        .root = dep.path("code"),
        .flags = flags.items,
        .files = &.{
            "Common/Assimp.cpp",                         "Common/DefaultLogger.cpp",                    "Common/Compression.cpp",
            "Common/BaseImporter.cpp",                   "Common/BaseProcess.cpp",                      "Common/PostStepRegistry.cpp",
            "Common/ImporterRegistry.cpp",               "Common/DefaultIOStream.cpp",                  "Common/IOSystem.cpp",
            "Common/DefaultIOSystem.cpp",                "Common/ZipArchiveIOSystem.cpp",               "Common/Importer.cpp",
            "Common/SGSpatialSort.cpp",                  "Common/VertexTriangleAdjacency.cpp",          "Common/SpatialSort.cpp",
            "Common/SceneCombiner.cpp",                  "Common/ScenePreprocessor.cpp",                "Common/SkeletonMeshBuilder.cpp",
            "Common/StandardShapes.cpp",                 "Common/TargetAnimation.cpp",                  "Common/RemoveComments.cpp",
            "Common/Subdivision.cpp",                    "Common/scene.cpp",                            "Common/Bitmap.cpp",
            "Common/Version.cpp",                        "Common/CreateAnimMesh.cpp",                   "Common/simd.cpp",
            "Common/material.cpp",                       "Common/AssertHandler.cpp",                    "Common/Exceptional.cpp",
            "Common/Base64.cpp",                         "CApi/CInterfaceIOWrapper.cpp",                "Material/MaterialSystem.cpp",
            "Geometry/GeometryUtils.cpp",                "AssetLib/glTF2/glTF2Importer.cpp",            "AssetLib/glTFCommon/glTFCommon.cpp",
            "PostProcessing/ArmaturePopulate.cpp",       "PostProcessing/CalcTangentsProcess.cpp",      "PostProcessing/ComputeUVMappingProcess.cpp",
            "PostProcessing/ConvertToLHProcess.cpp",     "PostProcessing/DeboneProcess.cpp",            "PostProcessing/DropFaceNormalsProcess.cpp",
            "PostProcessing/EmbedTexturesProcess.cpp",   "PostProcessing/FindDegenerates.cpp",          "PostProcessing/FindInstancesProcess.cpp",
            "PostProcessing/FindInvalidDataProcess.cpp", "PostProcessing/FixNormalsStep.cpp",           "PostProcessing/GenBoundingBoxesProcess.cpp",
            "PostProcessing/GenFaceNormalsProcess.cpp",  "PostProcessing/GenVertexNormalsProcess.cpp",  "PostProcessing/ImproveCacheLocality.cpp",
            "PostProcessing/JoinVerticesProcess.cpp",    "PostProcessing/LimitBoneWeightsProcess.cpp",  "PostProcessing/MakeVerboseFormat.cpp",
            "PostProcessing/OptimizeGraph.cpp",          "PostProcessing/OptimizeMeshes.cpp",           "PostProcessing/PretransformVertices.cpp",
            "PostProcessing/ProcessHelper.cpp",          "PostProcessing/RemoveRedundantMaterials.cpp", "PostProcessing/RemoveVCProcess.cpp",
            "PostProcessing/ScaleProcess.cpp",           "PostProcessing/SortByPTypeProcess.cpp",       "PostProcessing/SplitByBoneCountProcess.cpp",
            "PostProcessing/SplitLargeMeshes.cpp",       "PostProcessing/TextureTransform.cpp",         "PostProcessing/TriangulateProcess.cpp",
            "PostProcessing/ValidateDataStructure.cpp",
        },
    });
    mod.addCSourceFiles(.{
        .root = dep.path("contrib"),
        .flags = &.{ "-std=gnu99", "-fno-sanitize=undefined", "-DZ_HAVE_UNISTD_H" },
        .files = &.{
            "unzip/ioapi.c",  "unzip/unzip.c",  "zlib/adler32.c", "zlib/compress.c", "zlib/crc32.c",
            "zlib/deflate.c", "zlib/infback.c", "zlib/inffast.c", "zlib/inflate.c",  "zlib/inftrees.c",
            "zlib/trees.c",   "zlib/uncompr.c", "zlib/zutil.c",
        },
    });
    mod.addCSourceFile(.{ .file = b.path("src/stb_image.c"), .flags = &.{"-fno-sanitize=undefined"} });
    return mod;
}

// Jolt Physics + joltc (API C), compilati da sorgente; @import("jolt") espone joltc.h.
fn addJolt(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const joltc = b.dependency("joltc", .{});
    const jolt = b.dependency("jolt", .{});
    const translate = b.addTranslateC(.{
        .root_source_file = joltc.path("include/joltc.h"),
        .target = target,
        .optimize = optimize,
    });
    const mod = translate.createModule();
    mod.link_libcpp = true;
    mod.addIncludePath(joltc.path("include"));
    mod.addIncludePath(jolt.path(""));
    // Stessi define per Jolt e joltc, altrimenti i layout delle classi divergono.
    // ponytail: niente debug renderer, profiler, ObjectStream né compute GPU; SIMD dedotto dal target (Core.h)
    const flags: []const []const u8 = &.{ "-std=c++17", "-fno-rtti", "-fno-exceptions", "-fno-sanitize=undefined", "-DJPH_OBJECT_LAYER_BITS=32" };
    mod.addCSourceFiles(.{
        .root = joltc.path("src"),
        .flags = flags,
        .files = &.{ "joltc.cpp", "joltc_assert.cpp" },
    });
    mod.addCSourceFile(.{ .file = joltc.path("src/joltc.c"), .flags = &.{ "-fno-sanitize=undefined", "-DJPH_OBJECT_LAYER_BITS=32" } });
    mod.addCSourceFiles(.{
        .root = jolt.path("Jolt"),
        .flags = flags,
        .files = &.{
            "AABBTree/AABBTreeBuilder.cpp",
            "Compute/ComputeSystem.cpp",
            "Core/Color.cpp",
            "Core/Factory.cpp",
            "Core/IssueReporting.cpp",
            "Core/JobSystemSingleThreaded.cpp",
            "Core/JobSystemThreadPool.cpp",
            "Core/JobSystemWithBarrier.cpp",
            "Core/LinearCurve.cpp",
            "Core/Memory.cpp",
            "Core/Profiler.cpp",
            "Core/RTTI.cpp",
            "Core/Semaphore.cpp",
            "Core/StringTools.cpp",
            "Core/TickCounter.cpp",
            "Geometry/ConvexHullBuilder.cpp",
            "Geometry/ConvexHullBuilder2D.cpp",
            "Geometry/Indexify.cpp",
            "Geometry/OrientedBox.cpp",
            "Math/Vec3.cpp",
            "ObjectStream/SerializableObject.cpp",
            "Physics/Body/Body.cpp",
            "Physics/Body/BodyCreationSettings.cpp",
            "Physics/Body/BodyInterface.cpp",
            "Physics/Body/BodyManager.cpp",
            "Physics/Body/MassProperties.cpp",
            "Physics/Body/MotionProperties.cpp",
            "Physics/Character/Character.cpp",
            "Physics/Character/CharacterBase.cpp",
            "Physics/Character/CharacterVirtual.cpp",
            "Physics/Collision/BroadPhase/BroadPhase.cpp",
            "Physics/Collision/BroadPhase/BroadPhaseBruteForce.cpp",
            "Physics/Collision/BroadPhase/BroadPhaseQuadTree.cpp",
            "Physics/Collision/BroadPhase/QuadTree.cpp",
            "Physics/Collision/CastConvexVsTriangles.cpp",
            "Physics/Collision/CastSphereVsTriangles.cpp",
            "Physics/Collision/CollideConvexVsTriangles.cpp",
            "Physics/Collision/CollideSphereVsTriangles.cpp",
            "Physics/Collision/CollisionDispatch.cpp",
            "Physics/Collision/CollisionGroup.cpp",
            "Physics/Collision/EstimateCollisionResponse.cpp",
            "Physics/Collision/GroupFilter.cpp",
            "Physics/Collision/GroupFilterTable.cpp",
            "Physics/Collision/ManifoldBetweenTwoFaces.cpp",
            "Physics/Collision/NarrowPhaseQuery.cpp",
            "Physics/Collision/NarrowPhaseStats.cpp",
            "Physics/Collision/PhysicsMaterial.cpp",
            "Physics/Collision/PhysicsMaterialSimple.cpp",
            "Physics/Collision/Shape/BoxShape.cpp",
            "Physics/Collision/Shape/CapsuleShape.cpp",
            "Physics/Collision/Shape/CompoundShape.cpp",
            "Physics/Collision/Shape/ConvexHullShape.cpp",
            "Physics/Collision/Shape/ConvexShape.cpp",
            "Physics/Collision/Shape/CylinderShape.cpp",
            "Physics/Collision/Shape/DecoratedShape.cpp",
            "Physics/Collision/Shape/EmptyShape.cpp",
            "Physics/Collision/Shape/HeightFieldShape.cpp",
            "Physics/Collision/Shape/MeshShape.cpp",
            "Physics/Collision/Shape/MutableCompoundShape.cpp",
            "Physics/Collision/Shape/OffsetCenterOfMassShape.cpp",
            "Physics/Collision/Shape/PlaneShape.cpp",
            "Physics/Collision/Shape/RotatedTranslatedShape.cpp",
            "Physics/Collision/Shape/ScaledShape.cpp",
            "Physics/Collision/Shape/Shape.cpp",
            "Physics/Collision/Shape/SphereShape.cpp",
            "Physics/Collision/Shape/StaticCompoundShape.cpp",
            "Physics/Collision/Shape/TaperedCapsuleShape.cpp",
            "Physics/Collision/Shape/TaperedCylinderShape.cpp",
            "Physics/Collision/Shape/TriangleShape.cpp",
            "Physics/Collision/TransformedShape.cpp",
            "Physics/Constraints/ConeConstraint.cpp",
            "Physics/Constraints/Constraint.cpp",
            "Physics/Constraints/ConstraintManager.cpp",
            "Physics/Constraints/ContactConstraintManager.cpp",
            "Physics/Constraints/DistanceConstraint.cpp",
            "Physics/Constraints/FixedConstraint.cpp",
            "Physics/Constraints/GearConstraint.cpp",
            "Physics/Constraints/HingeConstraint.cpp",
            "Physics/Constraints/MotorSettings.cpp",
            "Physics/Constraints/PathConstraint.cpp",
            "Physics/Constraints/PathConstraintPath.cpp",
            "Physics/Constraints/PathConstraintPathHermite.cpp",
            "Physics/Constraints/PointConstraint.cpp",
            "Physics/Constraints/PulleyConstraint.cpp",
            "Physics/Constraints/RackAndPinionConstraint.cpp",
            "Physics/Constraints/SixDOFConstraint.cpp",
            "Physics/Constraints/SliderConstraint.cpp",
            "Physics/Constraints/SpringSettings.cpp",
            "Physics/Constraints/SwingTwistConstraint.cpp",
            "Physics/Constraints/TwoBodyConstraint.cpp",
            "Physics/DeterminismLog.cpp",
            "Physics/Hair/Hair.cpp",
            "Physics/Hair/HairSettings.cpp",
            "Physics/Hair/HairShaders.cpp",
            "Physics/Hair/RegisterHair.cpp",
            "Physics/IslandBuilder.cpp",
            "Physics/LargeIslandSplitter.cpp",
            "Physics/PhysicsScene.cpp",
            "Physics/PhysicsSystem.cpp",
            "Physics/PhysicsUpdateContext.cpp",
            "Physics/Ragdoll/Ragdoll.cpp",
            "Physics/SoftBody/SoftBodyCreationSettings.cpp",
            "Physics/SoftBody/SoftBodyMotionProperties.cpp",
            "Physics/SoftBody/SoftBodyShape.cpp",
            "Physics/SoftBody/SoftBodySharedSettings.cpp",
            "Physics/StateRecorderImpl.cpp",
            "Physics/Vehicle/MotorcycleController.cpp",
            "Physics/Vehicle/TrackedVehicleController.cpp",
            "Physics/Vehicle/VehicleAntiRollBar.cpp",
            "Physics/Vehicle/VehicleCollisionTester.cpp",
            "Physics/Vehicle/VehicleConstraint.cpp",
            "Physics/Vehicle/VehicleController.cpp",
            "Physics/Vehicle/VehicleDifferential.cpp",
            "Physics/Vehicle/VehicleEngine.cpp",
            "Physics/Vehicle/VehicleTrack.cpp",
            "Physics/Vehicle/VehicleTransmission.cpp",
            "Physics/Vehicle/Wheel.cpp",
            "Physics/Vehicle/WheeledVehicleController.cpp",
            "RegisterTypes.cpp",
            "Renderer/DebugRenderer.cpp",
            "Renderer/DebugRendererPlayback.cpp",
            "Renderer/DebugRendererRecorder.cpp",
            "Renderer/DebugRendererSimple.cpp",
            "Skeleton/SkeletalAnimation.cpp",
            "Skeleton/Skeleton.cpp",
            "Skeleton/SkeletonMapper.cpp",
            "Skeleton/SkeletonPose.cpp",
            "TriangleSplitter/TriangleSplitter.cpp",
            "TriangleSplitter/TriangleSplitterBinning.cpp",
            "TriangleSplitter/TriangleSplitterMean.cpp",
        },
    });
    return mod;
}

// SDL3 ufficiale compilato con CMake (deve essere nel PATH) col compilatore di sistema.
// Configure + build + install in un unico step, così la cache di zig lo rifà solo se cambia la versione.
// Restituisce il prefix di installazione: include/, lib/ e su Windows bin/SDL3.dll.
fn addSdl(b: *std.Build) std.Build.LazyPath {
    const script = b.addWriteFiles().add("sdl.cmake",
        \\set(cfg -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_LIBDIR=lib -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_TEST_LIBRARY=OFF -DSDL_EXAMPLES=OFF -DSDL_X11_XSCRNSAVER=OFF -DSDL_X11_XTEST=OFF)
        \\execute_process(COMMAND ${CMAKE_COMMAND} -S ${SRC} -B ${BUILD} ${cfg} COMMAND_ERROR_IS_FATAL ANY)
        \\execute_process(COMMAND ${CMAKE_COMMAND} --build ${BUILD} --config Release --parallel COMMAND_ERROR_IS_FATAL ANY)
        \\execute_process(COMMAND ${CMAKE_COMMAND} --install ${BUILD} --config Release --prefix ${PREFIX} COMMAND_ERROR_IS_FATAL ANY)
        \\
    );
    const cmd = b.addSystemCommand(&.{"cmake"});
    cmd.addPrefixedDirectoryArg("-DSRC=", b.dependency("sdl", .{}).path(""));
    _ = cmd.addPrefixedOutputDirectoryArg("-DBUILD=", "build");
    const prefix = cmd.addPrefixedOutputDirectoryArg("-DPREFIX=", "prefix");
    cmd.addArg("-P");
    cmd.addFileArg(script);
    _ = cmd.captureStdOut(.{});
    return prefix;
}
