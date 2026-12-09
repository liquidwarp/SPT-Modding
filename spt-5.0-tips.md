# SPT 5.0 modding tips

## Building a client plugin

On BE build 48982, client plugins target `net10.0` and start in `BepInEx.Unity.IL2CPP.BasePlugin.Load()`. Reference the loader assemblies in `BepInEx/core` and the generated game wrappers in `BepInEx/interop` from the target installation. Two SPT revisions can share an EFT build and still ship different wrappers.

- **SPT helpers.** Reference the assemblies you use, such as `SPTushonka.Reflection.dll` and `SPTushonka.Common.dll`, from `BepInEx/plugins/sptushonka`. Use `BepInDependency` to declare a runtime dependency on `com.sptushonka.custom` when your plugin requires it. When your plugin initializes SPT’s main-thread dispatcher, call `SPTushonka.Reflection.Il2Cpp.MainThread.Install(this)` in `Load()`.
- **Unity components.** Register custom types before enabling patches that use them. Use `ClassInjector.RegisterTypeInIl2Cpp<T>()` for individual types, or SPT’s `Il2CppInjection.RegisterAll(typeof(Plugin).Assembly, Log)` for assembly-wide registration, substituting your plugin’s entry type. Give each injected `MonoBehaviour` an `IntPtr` constructor that forwards the pointer to its base class. When a `GameObject` constructor takes component types, pass `Il2CppType.Of<T>()`.
- **Shared client/server source.** When both projects target .NET 10, both define `NET10_0_OR_GREATER`. If shared code needs a different type on each side, define a client-specific compilation symbol in the client project.

## Server mods on BE 0208cf7 (EFT 48982)

The server builds with the .NET 11 SDK and C# 15 and runs on .NET 10. A server mod can keep targeting `net10.0` and use the .NET 10 SDK to consume the new union types. [Server build settings](https://github.com/SP-Tushonka/server-csharp/blob/0208cf7/Build.props) · [SDK selection](https://github.com/SP-Tushonka/server-csharp/blob/0208cf7/global.json)

- **Inventory and customization.** With the .NET 10 SDK, read the union struct’s `Value` property. For `Item.Location`, `To.Location` and `Container.Location`, use `item.Location?.Value is ItemLocation grid` for a grid position or `item.Location?.Value is int index` for a numbered position. An absent location matches neither case. The same pattern on `CustomizationProperties.Prefab` yields a `Prefab` or a `string`. `StringOrInt` compares and hashes by contained value, so integer `7` and string `"7"` remain distinct dictionary keys. [Server API changes](https://github.com/SP-Tushonka/server-csharp/compare/a4cd1c2...0208cf7)
- **Per-player quest edits.** `QuestHelper.GetClientQuests` returns shallow copies. You can set a returned quest’s status or replace an entry in its rewards dictionary. Calling `Clear()` on an existing reward list also clears the database’s list. To remove rewards for one player, assign a new list to that entry. To edit a condition or reward object, copy it and the containers leading to it first. [QuestHelper.CopyForClient](https://github.com/SP-Tushonka/server-csharp/blob/0208cf7/Libraries/SPTushonka.Server.Core/Helpers/Quest/QuestHelper.cs)
- **Per-bot loadout edits.** `BotGenerator.CloneBotTemplate` shares `WeaponBuilds`, `EquipmentBuilds` and `ModWeights` with the database, including on the selected difficulty variant. An in-place edit can affect later bots of that role. For a one-bot change, give the clone its own copy of the collection and any entry you will mutate. The base template also shares difficulty, experience, names, health and skills. [BotGenerator.CloneBotTemplate](https://github.com/SP-Tushonka/server-csharp/blob/0208cf7/Libraries/SPTushonka.Server.Core/Generators/Bot/BotGenerator.cs)
- **Reflection and JSON extension data.** The server build skips value types when injecting `_extensionData`. Reflection code that walks server models must allow for an absent field on `MongoId`, `Vector2` and `Vector3`. [Extension-data patch](https://github.com/SP-Tushonka/server-csharp/blob/0208cf7/Patches/Ceciler.JsonExtensionData/JsonExtensionDataPatch.cs)

## Comparing native objects

Two managed wrappers can represent the same native object, even when one exposes an interface and the other a concrete class. Audit uses of `ReferenceEquals` in ownership checks, session-change detection, caches and guards that recheck state after an `await`. For item comparisons, use a template ID when you mean the item model and native identity when you mean a particular live instance.

The following helper accepts both interface and class wrappers. Two nulls compare equal. With two distinct, non-null wrappers, the native pointer determines equality.

```csharp
// IIl2CppObjectBase is in Il2CppInterop.Runtime.InteropTypes.
internal static bool Same(IIl2CppObjectBase left, IIl2CppObjectBase right) =>
    ReferenceEquals(left, right) ||
    (left != null && right != null && left.Pointer == right.Pointer);
```

When a generated property returns an IL2CPP interface, C# `is` and `as` inspect the managed wrapper. Test the native type with `((Il2CppObjectBase)value)?.TryCast<T>()`, where `T` is the concrete interop type. A successful cast returns a wrapper you can use directly.

## Patching IL2CPP code

- **Hook signatures.** Check the generated wrapper for the exact overload, argument names and types, and return type. When a native field appears as a wrapper property, read it through `__instance` in place of Harmony’s `___field` injection or `AccessTools.FieldRefAccess`. A constructor can take `Il2CppReferenceArray<T>` and `Il2CppSystem.Action`. For a native nullable result, assign `new Il2CppSystem.Nullable<T>()` to `__result` to return an empty value. If an enum argument gets boxed twice, look for a caller that takes the concrete enum type.
- **Optional nullable arguments.** On EFT 48982 (BE `a4cd1c2` and `0208cf7`), some generated methods declare an optional `Il2CppSystem.Nullable<T>` parameter with a managed `null` default, then unconditionally unbox it. If a call fails in `Il2CppObjectBaseToPtrNotNull`, inspect the generated wrapper. Pass `new Il2CppSystem.Nullable<T>()` explicitly when the native argument should have no value. For repeated calls, reuse an empty wrapper if the callee takes it by value.
- **Async hooks.** A postfix on a task-returning method runs when the method returns its task. If your hook needs the completed operation, capture the native `__result` and await `__result.AsManaged()` in a managed helper. To return a managed task to EFT, use `.ToIl2Cpp()`. These conversions are available in `SPTushonka.Reflection.Il2Cpp`.
- **Collection inputs and outputs.** Use `.ToIl2CppList()` for a managed sequence that EFT will read. When EFT fills or mutates a list, pass an `Il2CppSystem.Collections.Generic.List<T>` and read back that same instance. Converting a managed list at the call site creates a separate destination. For a repeated `NonAlloc` call, keep a reusable native list and clear it as required by the API.
- **Native event handlers.** When an event expects an existing game method as its handler, bind the native target and method with `Il2CppSystem.Delegate.CreateDelegate(Il2CppType.Of<Il2CppSystem.Action>(), target, methodName)` and cast to the expected delegate type. Match the signature and retain the delegate for unsubscription. A fresh forwarding lambda has its own identity.
- **Cleanup callbacks.** On EFT build 48982 with SPT BE revision `a4cd1c2`, use `lifetime.AddDisposable(destroy: Close)` for a profile or UI cleanup callback. The named argument selects the action overload, which converts the managed delegate to `Il2CppSystem.Action`. A positional lambda or method group can compile as `AddDisposable<System.Action>` and throw a `TypeInitializationException` in `MethodInfoStoreGeneric_AddDisposable` as soon as the hook registers it. To verify offline, inspect the call in the compiled plugin with ILSpy or Mono.Cecil. It should target `AddDisposable(System.Action)` for this example.
- **Shared methods.** Unrelated property setters can share one native body. Search the recovered methods for the target’s relative virtual address (RVA) before detouring a setter. For subscriptions tied to an object’s lifetime, choose a lifecycle method with its own body and unsubscribe on disposal.
- **Inlined constructors.** A native factory can inline a derived constructor and still call its base constructor. Trace the factory in `GameAssembly.dll`. If the base constructor is the reachable target, narrow the hook to the intended native type with `__instance.TryCast<TDerived>()` and check which other factories use that constructor.
- **Inlined helpers and overloads.** Use the generated `InlinedInto` attribute to find candidate callers, then inspect their native instructions. If the caller still invokes an inner overload, that overload can provide a hook. If the caller performs the entire operation inline, hook the caller at the appropriate point in its lifecycle.
- **Virtual dispatch.** `CallerCount(0)` can appear on an override reached through a virtual or interface slot. Trace the indirect call in the native caller and resolve the slot on the concrete type. If the same override handles validation and execution, identify the argument that distinguishes them. Keep validation free of side effects and recheck the conditions before applying changes.
- **Caller scope.** If the native caller inlines a helper, inspect which lower-level method it calls. When only one synchronous caller should see a change, its prefix can save the previous context in `__state` and set a thread-local context. Have the lower-level hook check that context and the relevant instance. Restore the previous value in the caller’s finalizer so nested calls and exceptions leave the scope intact.
- **Queued requests.** A queued operation can run after the active UI state changes. Use the arguments captured by the operation when constructing its request. If the request factory runs synchronously before the method returns its task, a prefix and finalizer can scope that data to request construction. If construction happens after an `await`, carry the data with the operation. Exercise each entry point that shares the factory using distinct inputs and inspect the outgoing requests.
- **Pooled controls.** A pooled Unity control can outlive its managed wrapper. If you change its caption or state, retain the wrapper and original values until you restore them on row reuse or screen close.
- **Button availability.** EFT can calculate button availability separately from click validation. Check both paths when blocking an action. Apply the UI restriction after EFT updates the button so its own restrictions still hold.

## Per-frame client performance

- **Reuse values already computed by the game.** Trace the native caller to see where it passes the value you need. Reading that argument can avoid repeated IL2CPP wrapper calls. Confirm that the value reflects the correct stage of the operation, then measure elapsed time and managed allocations across the full callback.
- **Check whether a feature is enabled before entering managed code.** BepInEx keeps bound configuration values in memory. If native code needs a setting on every update, copy its value at startup and refresh it on `SettingChanged`. Benchmark enabled and disabled paths separately.
- **Test fixed updates and rendering together.** Unity can run several fixed updates before rendering a frame. For time-dependent effects, define which update handles an event at a shared timestamp. Test transitions partway through a batch and check that each event is applied exactly once.

## Threads, cancellation and coroutines

- **Worker threads.** For a thread-safe operation that calls IL2CPP from a managed worker, such as native serialization, scope `using var attachment = MainThread.AttachToIl2Cpp();` to the synchronous native call. Keep that scope on one thread. For UI updates or other Unity main-thread work, dispatch the operation with `MainThread.Post(...)`. Attaching a worker leaves the code running on that worker.
- **Object lifetime.** When managed async work should end with its Unity component, bridge the native `destroyCancellationToken` by registering a managed `CancellationTokenSource.Cancel` callback. Pass the source’s token to the work and dispose the registration and source when the operation finishes. For a managed `IEnumerator` coroutine, convert the iterator at the Unity call site with `StartCoroutine(routine.ToIl2Cpp())`.

## Inventory addresses

An ancestry check such as `item.IsChildOf(container)` includes nested items. Inspect `item.CurrentAddress` when immediate placement matters. `TryCast<GridItemAddress>()` identifies an item lying in a grid, including a grid inside a nested container. `TryCast<SlotItemAddress>()` gives access to the specific occupied slot. A template ID alone cannot distinguish two slots that accept the same item.

## Sending inventory commands

On EFT build 48982 with SPT BE revision `a4cd1c2`, an ordinary queued inventory callback can fire before transmission. The `SendOperationRightNow` completion callback on that build runs after EFT applies `ProfileChanges`. When later code depends on updated inventory, await that completion and check the operation result before reading the inventory. Verify the order in the target build.

**Tracing a rejected move.** Match the timestamp in `Logs/log_*/backend_000.log` to the failed batch in `backend_queue_000.log` for the same session. Check the first failed command’s item ID, source owner (`fromOwner`), and destination against the server inventory. Error 228 (“Unable to edit a traders item”) can indicate an item ID missing from the source inventory. A client-side preview may pass a local fit check. Submit the server-confirmed item ID and owner when moving the actual item.

Two payload forms are useful at this boundary.

- **Managed command data.** Serialize the command with `System.Text.Json`, then parse it with the installation’s interop `Newtonsoft.Json.Linq.JObject.Parse`. Pass the resulting object to `SendOperationRightNow`.
- **Typed command.** An injected `CommandWithOwner` subclass can be passed directly. Provide an `IntPtr` constructor for wrapping an existing native instance. For creation with managed `new`, use `ClassInjector.DerivedConstructorPointer<T>()`, call `DerivedConstructorBody(this)`, then invoke the required native base constructor with `ClassInjector.InvokeBaseConstructor<CommandWithOwner>(this)`. Check the serialized field names and values against the server’s expected payload.

Either form can handle the `IResult` callback directly or expose it as a managed task through `TaskCompletionSource<IResult>`.

## Verifying behavior

- **Patch binding.** If a test host also loads server Harmony, load the compiled client plugin and the installation’s client Harmony in an isolated `AssemblyLoadContext`. Resolve each patch against the installed wrappers, check for a generated native method-pointer field with `GetIl2CppMethodInfoPointerFieldForGeneratedMethod`, and compare hook parameters and result types with the resolved overload. These checks can run offline.
- **Disposable client smoke tests.** On EFT 48982 (BE `0208cf7`), a copied client launched with `-batchmode -nographics` can exercise native detours and Unity events using temporary scene objects without loading a player profile. Include `EscapeFromTarkov_Data/RuntimeInitializeOnLoads.json` and `EscapeFromTarkov_Data/ScriptingAssemblies.json` in a reduced copy. If Unity exits after the BepInEx chainloader initializes, check the Unity log for failed manifest reads. Use a rendered game screen to verify layout.
- **Reusable test clients.** When caching a disposable client, fingerprint the source installation and the runtime files copied into it, including BepInEx and the generated interop assemblies. Initialize dependencies before creating test components. Check the Unity log for constructor errors even when later assertions pass.
- **Measuring hitches.** Interleave stock and modified runs under the same conditions. Time individual updates into preallocated storage and report percentiles and counts above a stated threshold. Include a workload with several fixed updates before one render. `GC.GetAllocatedBytesForCurrentThread()` measures managed allocation on the calling thread. Correlate timestamped GC events with slow frames before attributing a hitch to collection, and use presented frame times from a rendered run to assess visible stutter.
- **Incomplete native recovery.** If Cpp2IL cannot reconstruct a method that passes a delegate, follow the delegate in the native caller and inspect its target. To identify an unresolved runtime type check, compare its class metadata reference with a known type check in a successfully recovered method from the same binary.
- **Native behavior.** Use the matching interop export for callable signatures and the recovered export to locate candidate callers. Confirm call order and formulas in the installed `GameAssembly.dll`. For a known x64 `E8 rel32` direct call, `PEReader.GetSectionData(callRva)` gives access to the opcode and signed 32-bit displacement. The target RVA is `callRva + 5 + displacement`. A build-specific test can check that destination. Re-trace the caller if the test fails after an update, and use a running client to confirm the detour fires.
