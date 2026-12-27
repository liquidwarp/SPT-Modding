# SPT modding

Target **SPT 5.0** by default. The EFT client uses Unity 6 and IL2CPP. Assume the latest [local Il2CppInterop checkout](../References/SPT/Il2CppInterop/) and wrappers generated with it, but confirm with the user if they don't match the one present in the SPT instance. Consult the local Il2CppInterop source whenever you need to verify runtime behavior or how the generator produces wrappers. See [updating Il2CppInterop](#updating-il2cppinterop) for development between SPT patches.

[Setup](#development-setup) · [Client](#client-plugins) · [Game types](#working-with-game-types) · [Patches](#patching-il2cpp-code) · [Lifetimes](#object-lifetimes) · [Performance](#per-frame-client-performance) · [Inventory](#inventory-commands) · [Server](#server-mods) · [Testing](#verifying-behavior)

## Workspace and boundaries

- Mod repositories are siblings of this checkout. Look in `../Forks` for maintained forks and `../References` for third-party sources. Follow the structure and build process of [SPT-Catalogue](../SPT-Catalogue/).
- Resolve the installation from `SPTPath` in `../SPT.5.0.local.props`. Leave installations, test instances and downloads untouched. You may install or uninstall only the mod in scope. Switch interop only on explicit request.
- For EFT code, consult `EFT-Decompiled` beside the installation folders. Match the snapshot to the executable product version and `-SPT-<version>` suffix. Read its README for source hashes and recovery limits. Use `Interop-*` for signatures and patch targets and `Recovered-Assembly-*` for game logic and callers. Check the installed wrappers when interop revisions differ. Recovered code is approximate, so verify critical behavior against the matching `GameAssembly.dll`.
- Use source when investigating other mods. If source is unavailable, ask before unpacking or decompiling them.
- Find the root cause and prefer the simplest fix. Ask before making incidental changes to gameplay, performance or unrelated code paths. Only stage or commit on explicit request. If staging partially, keep the staged tree buildable.
- If you suspect a bug in [BepInEx](../References/SPT/BepInXDX/) or [Il2CppInterop](../References/SPT/Il2CppInterop/), check the matching source and any relevant generated wrappers. If the defect is there, prefer fixing and testing it in that project. Keep any necessary mod workaround narrow and document why it’s needed and when to remove it.

## Mod documentation

Read the relevant docs before editing and update them alongside the implementation. Check changed descriptions against the source and verify relative links from the file that contains them.

Use the mod’s existing docs where applicable.

- `README.md` explains player-facing features, requirements, settings and controls.
- `Docs/DESIGN.md` records behavior, design decisions, compatibility findings and feature checks.
- `Docs/PATCHES.md` lists patch targets, hook types and source links. Update entries and totals when patches change. Count each runtime target once, even when several hooks share it. List test-only hooks separately.

## Privacy

- Use repository-relative paths in shared files. Resolve profile paths with `$HOME` or `$env:USERPROFILE`. Keep local settings outside version control.
- Use synthetic test data. Keep private names, usernames, emails, machine names, credentials and account data out of source, docs, fixtures, screenshots, logs and releases. Preserve required public attribution.
- Check new files and both working and staged changes before committing. Map release build paths to a neutral prefix and inspect archives and bundled binaries, including embedded assemblies, for local source and debug-symbol paths.

## Building and testing

- Leave in-game UI testing to human testers. Do not use Computer Use or other desktop automation to operate the game.
- Use Windows, PowerShell 7 and the .NET 10 SDK. Build mods with `./build.ps1`, never directly with `dotnet build`. Run `./build.ps1 -Test` where supported. Use install switches only when installation is intended.
- With Fika, a headless client can host raids and run bot logic. Check whether it needs the client plugin too. Never install server components on a headless client.
- Save relevant logs before relaunching. BepInEx and SPT may overwrite them. See [verification and diagnostics](#verifying-behavior).

## Client rules

- Keep the plugin entry point discoverable without other mods. Follow the [dependency rules](#plugin-dependencies) for required and optional plugins. Avoid depending on other mods' private methods.
- Use SPT's `ModulePatch` for client patches. Direct Harmony registration violates `SPT0014`. Harmony lookup and ordering helpers are fine. Check the [native target](#patching-il2cpp-code), especially for generics and inherited methods.
- Minimize recurring allocations on both the Unity and CoreCLR heaps. Either collector may be disabled in raids. Avoid LINQ in client code and keep it out of raids. See [client performance](#per-frame-client-performance).
- Use Unity's overloaded null check for `UnityEngine.Object`. The `?.` and `??` operators bypass it and can treat a destroyed object as live.
- Before changing callbacks, coroutines or injected components, read [object lifetimes](#object-lifetimes). Release subscriptions and owner state on teardown.

## Development setup

Set `SPTPath` to the absolute installation root in `../SPT.5.0.local.props`, beside `SPT-Modding.code-workspace`. The mods' `Directory.Build.props` files pick it up for the editor and `./build.ps1`. Reload the solution after switching instances. For a single build, pass `./build.ps1 -SPTPath $instance`. Servitor uses the path only for `-Install` and accepts `-InstallPath`.

### Updating Il2CppInterop

The interop guidance reflects source revision `c7ec9bc`. Game examples use EFT 48982. The commit after `+` in the DLL product version distinguishes builds with the same package version.

Run [Set-InstalledInterop.ps1](Set-InstalledInterop.ps1) from this repository with PowerShell 7.6 or later. The first command reports status. Close Tarkov before previewing or applying a change. Pass `-SPTPath $instance` to target a different installation.

```powershell
./Set-InstalledInterop.ps1
./Set-InstalledInterop.ps1 -Revision HEAD -WhatIf
```

To upgrade a development instance ahead of SPT, run `./Set-InstalledInterop.ps1 -Revision HEAD`. A commit hash also works. The four matching DLLs must already exist in the checkout's Release output or the NuGet cache. Launch SPT normally so BepInEx regenerates wrappers before rebuilding mods. A runtime DLL swap alone cannot change generated calls.

The first switch saves the original DLLs, wrappers and Unity libraries in `<SPTPath>.InteropBackup`. Further switches preserve that backup. With Tarkov closed, `./Set-InstalledInterop.ps1 -Restore` verifies and restores the original set. The [switching and rollback tests](Tests/Test-InstalledInterop.ps1) use a disposable installation and the cached packages listed in the script.

### Switching BepInEx

Use [Set-InstalledBepInEx.ps1](Set-InstalledBepInEx.ps1) with PowerShell 7.6 or later. Run it without arguments for status. Close Tarkov before previewing, installing or restoring. Use `-SPTPath` to select another instance.

```powershell
./Set-InstalledBepInEx.ps1
./Set-InstalledBepInEx.ps1 -Revision HEAD -WhatIf
./Set-InstalledBepInEx.ps1 -Revision HEAD
```

`HEAD` and commit hashes resolve in [BepInXDX](../References/SPT/BepInXDX/). Build the desired revision there with `./build.ps1 --target=Compile` or provide a complete matching set in the NuGet cache. The script replaces only the four managed BepInEx DLLs in `BepInEx/core`. Use a revision compatible with the installed native loader, .NET runtime and dependencies. Il2CppInterop, generated wrappers, configuration and plugins stay in place.

The first switch preserves the original DLLs in `<SPTPath>.BepInExBackup`. Run `./Set-InstalledBepInEx.ps1 -Restore` to verify the game build and backup hashes and restore those DLLs. The [switching and rollback tests](Tests/Test-InstalledBepInEx.ps1) use a disposable instance. When measuring steady-state allocations, wait until Unity has entered its update loop. The startup hook can still be active during plugin loading.

## Client plugins

Target `net10.0`. Use [Catalogue's client project](../SPT-Catalogue/Client/Catalogue.Client.csproj) and [plugin entry point](../SPT-Catalogue/Client/Plugin.cs) as examples.

- Reference the target installation's loader in `BepInEx/core`, generated game assemblies in `BepInEx/interop` and SPT helpers in `BepInEx/plugins/sptushonka`. Use a client-specific compilation symbol for shared code since the server also targets .NET 10.
- `EscapeFromTushonka.GameLibs` includes the analyzers and source generator. Projects using local DLLs can reference `SPTushonka.Analyzers.IL2CPP` with `PrivateAssets="all"` from the [SPT feed](../References/SPT/wiki/modding/NuGet_Packages.md). Match the package revision to the target build.
- In `BasePlugin.Load()`, attach a `MonoBehaviour` with `AddComponent<T>()` for `Update`, `OnGUI` and coroutines. Give injected components a public `IntPtr` constructor forwarding to `base`. Pass `Il2CppType.Of<T>()` to a `GameObject` constructor that takes component types.
- `new` and `AddComponent<T>()` can register injected types on first use. If EFT creates them first through JSON or a prefab, call `Il2CppInjection.RegisterAll(typeof(Plugin).Assembly, Log)` in `Load()` or register individual types with `ClassInjector.RegisterTypeInIl2Cpp<T>()`.
- Build AssetBundles with the matching Unity editor (`6000.5.7f1` for EFT 48982). With `SPTushonka.Reflection.Il2Cpp`, use `bundle.LoadAsset<GameObject>(path)`. Call `asset.KeepLoaded()` if the asset must survive `Resources.UnloadUnusedAssets()` after you release the last reference. Verify rendering in game.

### Plugin dependencies

- **SPT version.** [PrePatch](../References/SPT/modules/SPTushonka.PrePatch/Tushonka/StartupChecks.cs) checks each DLL under `BepInEx/plugins` outside the `sptushonka` folder. It compares the highest `SPTushonka.*` assembly version referenced by that DLL with its own. A major or minor mismatch stops startup with `Outdated Mods`. Check the compiled references of the DLL named in the log, which can be a bundled helper. The analyzer package version follows the EFT build.
- **Assembly conflicts.** Set `Private="false"` on interop references. Exclude DLLs whose filenames match those in `BepInEx/interop` from the client package, including transitive dependencies. [BepInXDX](../References/SPT/BepInXDX/Runtimes/Unity/BepInEx.Unity.IL2CPP/Il2CppInteropManager.cs) prefers the game assembly over a plugin copy and logs `Ignored ...`. For managed JSON use `System.Text.Json` to avoid a collision with the game's `Newtonsoft.Json.dll`.
- **Required.** Declare the supported version range with a hard dependency such as `[BepInDependency("example.inventory", "^1.2.0")]`. A bare version requires an exact match. The [chainloader](../References/SPT/BepInXDX/BepInEx.Core/Bootstrap/BaseChainloader.cs) checks the GUID and version before loading your plugin assembly, so direct references to the required public API are fine. Derive the entry point directly from `BasePlugin`. If its base class comes from a missing mod, discovery can skip your plugin before reporting the dependency error.
- **Optional.** Use `BepInDependency.DependencyFlags.SoftDependency` for load order. Check that a compatible plugin loaded before enabling the integration. SPT's patch and injection scans enumerate assembly types. Keep optional-mod types out of the main assembly's signatures, fields and class layouts. Use reflection or a separate DLL loaded after the compatibility check.

Test with the dependency absent, outside the supported range and compatible. For a hard dependency, verify BepInEx names the problem and skips your plugin in the first two cases. For a soft dependency, verify the rest of your plugin still works.

### Game-visible classes

Use `SPTushonka.GameClasses` for [generated classes and fields](../References/SPT/wiki/modding/SPT_50_Modding/Working_With_IL2CPP.md#your-own-classes). Mark a partial class with `[GameClass]` and a partial property with `[GameField("target")]` to expose it under that name to EFT. Use `[GameComponent]` for an item component EFT must save. The game's JSON reader ignores managed `[JsonPropertyName]`. Test with the actual serializer.

- **Generic classes.** Keep injected classes and their mod-defined base classes non-generic. [ClassInjector](../References/SPT/Il2CppInterop/Il2CppInterop.Runtime/Injection/ClassInjector.cs) registers missing bases recursively and rejects even closed generic types and classes nested in generic types. Put generic logic in a managed helper.
- **Interfaces.** Let `ClassInjector` discover the IL2CPP interfaces a class adds. Explicit lists in `[Il2CppImplements]` or `RegisterTypeOptions.Interfaces` replace discovery. Include all parent interfaces the base class doesn't already supply. For example, a `MonoBehaviour` registering `IPointerClickHandler` explicitly also needs `IEventSystemHandler`.
- **Construction.** Declare a matching partial constructor for a native base constructor that takes arguments (`SPT0404`). Managed `new` runs the base constructor and then your optional `partial void OnCreated(...)`. JSON loading skips `OnCreated`. A base constructor can call a virtual override early, so check `ClassInjector.IsConstructing(this)` before accessing subclass state.
- **Overrides.** Match the game signature, including IL2CPP collections and `ref` parameters. Check BepInEx warnings if EFT still calls the base method. Inside an override, use `base.Method()`. From a patch, cache a delegate from `Il2CppBaseCall.CreateBaseCall<TDelegate>(methodInfo)` to avoid virtual dispatch back into the override.
- **Handwritten fields.** Use `Il2CppValueField<T>`, `Il2CppReferenceField<T>` or `Il2CppStringField`. `[Il2CppFieldName("target")]` exposes a public field under that name. `[Il2CppAttribute<T>]` applies the game's attribute to a class or injected field.

## Working with game types

### Identity and casts

Use a template ID to identify an item model. For a specific live item, compare native identity. `ReferenceEquals` compares managed wrappers and can miss two views of the same native instance. `Il2CppObjectBase.operator ==` compares pointers, while `Equals` and `GetHashCode` honor game overrides. Unity types have their own operators. A nonzero IL2CPP pointer alone cannot tell you whether Unity destroyed a component.

To compare reference objects across interface and class wrappers, use `IIl2CppObjectBase` from `Il2CppInterop.Runtime.InteropTypes`.

```csharp
internal static bool Same(IIl2CppObjectBase? left, IIl2CppObjectBase? right) =>
    ReferenceEquals(left, right) ||
    (left is not null && right is not null && left.Pointer == right.Pointer);
```

- **Weak keys.** A `ConditionalWeakTable` uses managed reference identity. The [object pool](../References/SPT/Il2CppInterop/Il2CppInterop.Runtime/Runtime/Il2CppObjectPool.cs) can return a different wrapper for the same live native object. A cache miss is safe for [data you can recompute](../SPT-Catalogue/Client/GearClient.Items.cs). Keep state that must survive wrapper changes on a stable owner and clear it on teardown.
- **Classes.** Use C# pattern matching or `as`. The [wrapper resolver](../References/SPT/Il2CppInterop/Documentation/SPT-Additions.md#most-derived-wrappers) also resolves closed generic classes such as `Il2CppSystem.Collections.Generic.List<Item>` behind an object or interface. Use `TryCast<T>()` for arrays or when the runtime cannot resolve a concrete wrapper or generic argument.
- **Values.** For a boxed struct or enum, check `if (value.TryUnbox<EPlayerSide>(out var side))`. Native structs such as `MongoID` and `DamageInfo` are managed classes. Their managed default is null and assignment shares a box. Construct them before accessing members and use `Clone()` for an independent copy. Map to managed data or provide a converter for `System.Text.Json`.
- **Nullable values.** Use `new Il2CppSystem.Nullable<T>()` for an empty native wrapper, including in `__result`. If a generated overload unboxes an optional parameter with `Il2CppObjectBaseToPtrNotNull`, pass the empty wrapper explicitly.
- **Generic arguments.** Use types IL2CPP knows. For a list of string arrays, use `Il2CppStringArray` as the element type. Register a mod-defined enum with `EnumInjector.RegisterEnumInIl2Cpp<TEnum>()` first. To extend a game enum, use `EnumInjector.InjectEnumValues<TEnum>(...)` and inspect new members through IL2CPP reflection. The generated managed definition stays unchanged.

### Collections and arrays

Managed and IL2CPP array conversions copy in both directions. Check compiled calls for implicit conversions inside loops. When EFT writes into a list or array, pass a native buffer and read back that same instance. For example, a managed `Plane[]` would lose the planes Unity wrote to a temporary copy.

```csharp
// Il2CppInterop.Runtime.InteropTypes.Arrays
private readonly Il2CppStructArray<Plane> _planes = new(6);

private void UpdatePlanes(Camera camera) => GeometryUtility.CalculateFrustumPlanes(camera, _planes);
private bool IntersectsFrustum(Bounds bounds) => GeometryUtility.TestPlanesAABB(_planes, bounds);
```

- Use `.ToIl2CppList()` to copy a managed sequence into a game list. For repeated reads, `.ToManagedList()` or `.ToManagedDictionary()` takes one snapshot. Elements can still be live game wrappers. Reuse buffers in hot paths.
- If a helper expects `Renderer[]`, assign `Renderer[] renderers = root.GetComponentsInChildren<Renderer>(true)` before the loop. Using `var` keeps the native array and can cause a copy at each call.
- A generated `Vector3` implements `Il2CppSystem.IEquatable<Vector3>`. CoreCLR looks for `System.IEquatable<Vector3>` and can box keys during comparison. For exact component equality, consider a managed tuple or comparer.

## Patching IL2CPP code

Derive from `ModulePatch`, override `GetTargetMethod()` and mark static hooks with `[PatchPrefix]`, `[PatchPostfix]` or `[PatchFinalizer]`. Prefer enabling them in `Load()` with `new PatchManager(this, autoPatch: true).EnablePatches()`. A static `[PatchReverse]` stand-in can call the original without re-entering the hook. Enable it before use.

### Choosing a target

1. **Resolve the exact overload.** Match the wrapper's argument names, types and result. For reflection and `AccessTools`, copy the parameter types from the generated signature. For `OfferViewList.GetOffers` use `[typeof(bool), typeof(Il2CppSystem.Action)]`. The `System.Action` overload forwards managed calls and EFT bypasses it. [Catalogue's constructor lookup](../SPT-Catalogue/Client/SpareMagazines.cs) uses `Il2CppReferenceArray<CompoundItem>` because `CompoundItem[]` would miss the target. [Check patch binding offline](#verifying-behavior).
2. **Trace native calls.** A transpiler sees only the wrapper (`SPT0005`). Restored Unity methods may lack a native target (`SPT0011`) or always throw (`SPT0107`). Check `InlinedInto` and inspect the caller for a reachable inner overload or base constructor (`SPT0001`/`SPT0002`). `CallerCount(0)` can still mean virtual or interface dispatch. Resolve the slot on the concrete type.
3. **Check for shared bodies.** Search recovered methods for the target RVA and check `DeclaringType` (`SPT0003`/`SPT0004`). Unrelated setters or different instantiations of `Generic<T>` can share one native entry point. Prefer a concrete caller or override with its own body. Competing patches can be load-order dependent.
4. **Exercise sibling paths.** `LocalGame` and `HideoutGame` inherit from different instantiations of `BaseLocalGame<T>`. For a shared raid hook, guard with `if (__instance.TryCast<LocalGame>() is not { } game) return;` and use `game` thereafter. In a boolean prefix, return `true` on mismatch so the original runs. Check `GameWorld.Create<T>` results too, since trader scenes can trigger it.

### Hook behavior

- **Fields.** Interop exposes native fields as public properties. Use `__instance` directly or `AccessTools.Property`. Harmony's `___field` and `FieldRefAccess` require managed fields (`SPT0008`). Patching property wrappers misses native field access (`SPT0010`).
- **Async results.** A postfix runs when the method returns its task. Await `__result.AsManaged()` to observe completion. Return a managed replacement with `.ToIl2Cpp()`. Both helpers live in `SPTushonka.Reflection.Il2Cpp`.
- **Caller scope.** To change a lower-level call for one synchronous caller, save the previous thread-local context in `__state`, check context and instance in the hook, then restore it in a finalizer. For queued work or an `await`, carry inputs with the operation. UI state can change before the request runs.
- **UI actions.** Check availability and click validation separately. Preserve EFT's own restrictions and keep validation free of side effects. Restore pooled controls on reuse or close. Retain the wrapper and original values until then.

### Native patches across client revisions

Resolve the generated method-pointer field for the exact overload. Verify the native class and method, then apply the instruction offset to `UnityVersionHandler.Wrap((Il2CppMethodInfo*)info).MethodPointer`. Check all sites before writing, including register and stack usage, field offsets and virtual slots.

For x64 `E8` calls and `E9` jumps, verify the opcode and resolved destination. Read the signed displacement with `PEReader.GetSectionData(callRva)`. The target is `callRva + 5 + displacement`. Re-trace the caller if the check fails.

Test the same compiled DLL on each supported client. For a native companion, version its initializer export whenever the callback layout or calling convention changes. Resolve it before passing the table or installing patches. Verify both mixed loader/DLL pairs leave patch sites intact.

## Object lifetimes

Unsubscribe handlers, dispose registrations, cancel pending work and release references to players, inventories and screens when an owner closes or is reused. Check late callbacks, inactive objects and reopening in the same frame.

- **Events.** Use a method group for `+=` and `-=` or save the same lambda for both. The [delegate cache](../References/SPT/Il2CppInterop/Il2CppInterop.Runtime/DelegateSupport.cs) holds a weak handle. A live native subscription still retains the managed handler and its captures. A wrapper can also keep the native delegate alive.
- **Cleanup.** Use `lifetime.AddDisposable(destroy: Close)` to select the action overload. A positional method group can bind to `AddDisposable<System.Action>` and fail when IL2CPP initializes the generic method.
- **Coroutines.** Save the iterator passed to `StartCoroutine`. Pass that same instance or the returned `Coroutine` to `StopCoroutine` on the same component. Interop [reuses the wrapper](../References/SPT/Il2CppInterop/Il2CppInterop.Runtime/ManagedArguments.cs) for an iterator. Calling the iterator method again creates another one.
- **Injected objects.** [Interop can release the strong handle](../References/SPT/Il2CppInterop/Il2CppInterop.Runtime/InteropTypes/Il2CppObjectBase.Lifetime.cs) only if finalizer registration succeeds and the first non-injected base is `Il2CppSystem.Object`, `MonoBehaviour` or `ScriptableObject`. Any IL2CPP-visible instance field declared by an injected class in the hierarchy that holds a reference or a struct containing references prevents release. Clearing the field releases its contents, but the field type still counts.

### Threads and cancellation

SPT Core installs a synchronization context. Managed awaits that capture it resume on Unity's main thread. For timer callbacks, `Task.Run` or `ConfigureAwait(false)`, check `MainThread.IsCurrent` and dispatch Unity work with `MainThread.Post(...)`.

For a thread-safe IL2CPP call on a managed worker, scope `using var attachment = MainThread.AttachToIl2Cpp()` to the synchronous call. Dispose on the same thread before any `await`. An attached worker still cannot run Unity main-thread operations.

To tie managed work to a component, register a managed `CancellationTokenSource.Cancel` with its native `destroyCancellationToken`. Pass the managed token to the work and dispose both the registration and source on completion.

### Investigating retention with HitchScope

Follow [HitchScope's recording guide](../SPT-HitchScope/AGENTS.md#trace-il2cpp-retention). Enable `Recording.MeasureInteropRetention` and repeat the workload with the suspected feature disabled as a control.

- Compare `count` for the same `kind`, `assembly` and `name` across complete, warmed-up `menu` snapshots. `delta` uses the previous completed snapshot of any phase. Delegate targets can outlive wrappers, so inspect them separately.
- Check `clr_gen2` and `unity_collections` between snapshots. Eligible injected objects need two native finalizations without an intervening pointer read before managed code takes over. A single high count cannot establish a leak.
- During asset unloading, [GatherRoot](../References/SPT/Il2CppInterop/Il2CppInterop.Runtime/Injection/ManagedReferenceRoots.cs) calls `GC.Collect()`. If a mod starts a CoreCLR no-GC region during raid setup, recheck `GCSettings.LatencyMode` at deployment. Track Unity GC mode independently.

## Per-frame client performance

**Avoid recurring allocations first.** Even short-lived objects occupy space until their heap's collector runs. Measure both heaps. `GC.GetAllocatedBytesForCurrentThread()` misses other threads and native allocations.

- Reuse a value the game already passes to the hook when it represents the right stage of the operation. Share stable callbacks across items while keeping each item's mutable state separate. For frequent delays, consider a deadline in existing state using the same clock and cancellation rules.
- Generated wrappers can return primitives and structs without boxing. [Generic value returns](../References/SPT/Il2CppInterop/Il2CppInterop.Runtime/IL2CPP.Invoke.cs) box the first result to check size and keep boxing if the native value is larger. Measure cold and warmed-up calls separately.
- In IMGUI, cache `GUIContent` and option arrays. Pass a shared `Il2CppReferenceArray<GUILayoutOption> noOptions = new(0)` to calls such as `GUILayout.BeginVertical(noOptions)` to avoid repeated empty native arrays.
- For native callbacks, refresh cached settings on `SettingChanged`. Verify any direct `m_CachedPtr` offset against installed Unity metadata.
- Unity can run multiple fixed updates per rendered frame. Test transitions partway through a batch and two starts on the same object at one timestamp. Reset per-effect state on each start and verify each event is applied once.

## Inventory commands

`item.IsChildOf(container)` includes nested items. Inspect `item.CurrentAddress` for immediate placement. A `GridItemAddress` identifies the grid and a `SlotItemAddress` identifies the occupied slot. A template ID cannot distinguish two slots that accept the same item.

On EFT 48982, a queued callback can fire before transmission. When later code needs updated inventory, use `SendOperationRightNow`, await completion and check `IResult`. Verify the callback runs after `ProfileChanges` on the target build. A `TaskCompletionSource<IResult>` can bridge the callback to managed code.

- For managed data, serialize with `System.Text.Json` and parse with the installation's interop `Newtonsoft.Json.Linq.JObject.Parse`.
- For typed data, pass a [game-visible](#game-visible-classes) `CommandWithOwner` subclass directly. Check field names and values against the server payload.
- For a rejected move, match the timestamp in `Logs/log_*/backend_000.log` to the batch in `backend_queue_000.log`. Check the first failed command's item ID, `fromOwner` and destination against server inventory. Error 228 can indicate a missing item in the source inventory even when a local preview fits.

## Server mods

Target `net10.0` and reference the installation's assemblies or matching `SPTushonka.*` packages. Set a compatible metadata range such as `SptVersion = new("~5.0.0")`. If no mods load, check the [validator](../References/SPT/server-csharp/SPTushonka.Server/Modding/ModValidator.cs) log for a version mismatch in any mod.

### Game data

- **Items and quests.** Use `ItemTpl` and `QuestTpl` for the target database. Check `templateTable.Quests.TryGetValue` before editing a quest. For all headwear, use `itemHelper.IsOfBaseclass(item.Id, BaseClasses.HEADWEAR)`. Comparing `Parent` alone misses subcategories. Check flea access through `Properties.RagfairLevelToTrade`.
- **Quest text.** Stock `quest.Localization` takes precedence over global locales. Update the applicable languages, for example `quest.Localization["en"][$"{quest.Id} description"]` when English is present. `CustomQuestService` quests can use global locales.
- **Custom data.** Test deserialization against the [quest model](../References/SPT/server-csharp/Libraries/SPTushonka.Server.Core/Models/Eft/Common/Tables/Quest.cs), including status, progress source, modes, arena locations and messages. Base custom maps on a current `base.json`. Give unknown map IDs a fallback and measure stock loot per map before applying multipliers.
- **Bots.** Index `botTable.Types` with `Roles.PmcUsec` and `Roles.PmcBear` from `SPTarkov.Server.Core.Constants` (`pmcusec` and `pmcbear`). Edit `BossLocationSpawn` for custom PMC waves or Reserve raider chances.
- **Union types.** With the .NET 10 SDK, match `item.Location?.Value is ItemLocation grid` or `item.Location?.Value is int index`. Write `new ItemLocationOrIndex(grid)` or `new ItemLocationOrIndex(index)`. `GetParsedLocation()` returns null for missing locations and indices. `GetCartridgePosition()` returns zero for a missing location and −1 for a grid. `CustomizationProperties.Prefab` holds a `Prefab` or string. `StringOrInt` distinguishes `7` from `"7"`.
- **Reflection.** Allow for missing `_extensionData` on value types such as `MongoId`, `Vector2` and `Vector3`.

### Isolating per-player and per-bot changes

A follow-up route for `/client/quest/list` or `/client/items/prices/` receives empty `output`. Returning it clears the [streamed body](../References/SPT/server-csharp/Libraries/SPTushonka.Server.Core/Routers/HttpRouter.cs). Edit the result of `QuestController.GetClientQuests` or `TraderController.GetItemPrices` before serialization.

| Data | What to copy before editing |
| --- | --- |
| [Prices](../References/SPT/server-csharp/Libraries/SPTushonka.Server.Core/Controllers/TraderController.cs) | `response.Prices` points to a shared cache. Use `if (response.Prices is { } prices) response.Prices = new(prices);` |
| [Quests](../References/SPT/server-csharp/Libraries/SPTushonka.Server.Core/Helpers/Quest/QuestHelper.cs) | Client copies are shallow. Replace a reward list instead of clearing it. Copy a nested condition or reward and the containers leading to it. |
| [Bot loadouts](../References/SPT/server-csharp/Libraries/SPTushonka.Server.Core/Generators/Bot/BotGenerator.cs) | `CloneBotTemplate` shares `WeaponBuilds`, `EquipmentBuilds` and `ModWeights` even on the selected difficulty variant. The base template also shares difficulty, experience, names, health and skills. Copy the collection and entries you mutate. |

## Verifying behavior

- **Patch binding.** Build to catch patches that were never enabled (`SPT0013`). Resolve targets against the installed wrappers and check hook parameters and results. `Il2CppInteropUtils.GetIl2CppMethodInfoPointerFieldForGeneratedMethod(target)` should return a field for a generated native method. If the test host loads server Harmony, isolate the client plugin and client Harmony in an `AssemblyLoadContext`. Confirm native calls reach the patch in game.
- **Disposable clients.** Use `-batchmode -nographics` to exercise detours and Unity events with temporary scene objects. Include `RuntimeInitializeOnLoads.json` and `ScriptingAssemblies.json` under `EscapeFromTarkov_Data`. Fingerprint cached copies including BepInEx and wrappers. Initialize dependencies before creating components and check Unity logs for constructor errors. Verify layout in a rendered client.
- **Frame pacing.** Interleave stock and modified runs. Time updates into preallocated storage and report percentiles and counts over a stated threshold. To exercise multiple physics ticks, request 30 FPS with a 1/120-second fixed step and count actual `FixedUpdate` calls. Correlate GC events with slow frames and use presented frame times for visible stutter.
- **Startup and shutdown.** If BepInEx never creates `LogOutput.log`, check `tushonka.log` in the game root. Exercise background tasks and verify the client exits. If shutdown hangs, look for workers still attached to IL2CPP (`SPT0201`).
- **Native crashes.** Search `BepInEx/LogOutput.log` for `Native crash` or `Unhandled exception, the process is ending`. For an access violation in `GameAssembly.dll`, locate the offset in the matching recovered snapshot using `RVA <= offset < RVA + Length`. A low fault address can indicate a null pointer plus a field offset. Fail-fast exits can bypass logging.
- **Incomplete recovery.** Use the interop export for signatures and recovered code for candidate callers. Confirm call order and formulas in the matching `GameAssembly.dll`. If Cpp2IL loses a delegate call, follow the target in the native caller. For an unresolved type check, compare its metadata reference with a known check from the same binary.
