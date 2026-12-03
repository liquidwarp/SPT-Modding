# SPT 5.0 modding tips

## Building a client plugin

On BE build 48982, client plugins target `net10.0` and start in `BepInEx.Unity.IL2CPP.BasePlugin.Load()`. Reference the loader assemblies in `BepInEx/core` and the generated game wrappers in `BepInEx/interop` from the target installation. Two SPT revisions can share an EFT build and still ship different wrappers.

- **SPT helpers.** Reference the assemblies you use, such as `SPTushonka.Reflection.dll` and `SPTushonka.Common.dll`, from `BepInEx/plugins/sptushonka`. Use `BepInDependency` to declare a runtime dependency on `com.sptushonka.custom` when your plugin requires it. If you use SPT’s main-thread dispatcher, call `SPTushonka.Reflection.Il2Cpp.MainThread.Install(this)` in `Load()`.
- **Unity components.** Register each custom `MonoBehaviour` with `ClassInjector.RegisterTypeInIl2Cpp<T>()` before a patch can attach it. Give the component an `IntPtr` constructor that forwards the pointer to its base class. When a `GameObject` constructor takes component types, pass `Il2CppType.Of<T>()`.
- **Shared client/server source.** When both projects target .NET 10, both define `NET10_0_OR_GREATER`. If shared code needs a different type on each side, define a client-specific compilation symbol in the client project.

## Comparing native objects

Two managed wrappers can represent the same native object, even when one exposes an interface and the other a concrete class. Audit uses of `ReferenceEquals` in ownership checks, session-change detection, caches and guards that recheck state after an `await`. For item comparisons, use a template ID when you mean the item model and native identity when you mean a particular live instance.

The following helper accepts both interface and class wrappers. Two nulls compare equal. With two distinct, non-null wrappers, the native pointer determines equality.

```csharp
// IIl2CppObjectBase is in Il2CppInterop.Runtime.InteropTypes.
internal static bool Same(IIl2CppObjectBase left, IIl2CppObjectBase right) =>
    ReferenceEquals(left, right) ||
    (left != null && right != null && left.Pointer == right.Pointer);
```

## Patching IL2CPP code

- **Hook signatures.** Check the generated wrapper for the exact overload, argument names and types, and return type. When a native field appears as a wrapper property, read it through `__instance` in place of Harmony’s `___field` injection or `AccessTools.FieldRefAccess`. A constructor can take `Il2CppReferenceArray<T>` and `Il2CppSystem.Action`. For a native nullable result, assign `new Il2CppSystem.Nullable<T>()` to `__result` to return an empty value. If an enum argument gets boxed twice, look for a caller that takes the concrete enum type.
- **Tasks and collections.** Match EFT’s types at the hook boundary. With `SPTushonka.Reflection.Il2Cpp`, use `.AsManaged()` to await an EFT task and `.ToIl2Cpp()` to return a managed task through a native `__result`. Use `.ToIl2CppList()` when passing a managed sequence to an EFT API that expects a native list or enumerable. Resume on Unity’s main thread before touching Unity objects.
- **Shared methods.** Unrelated property setters can share one native body. Search the recovered methods for the target’s relative virtual address (RVA) before detouring a setter. For subscriptions tied to an object’s lifetime, choose a lifecycle method with its own body and unsubscribe on disposal.
- **Caller scope.** If the native caller inlines a helper, inspect which lower-level method it calls. When only one synchronous caller should see a change, its prefix can save the previous context in `__state` and set a thread-local context. Have the lower-level hook check that context and the relevant instance. Restore the previous value in the caller’s finalizer so nested calls and exceptions leave the scope intact.
- **Pooled controls.** A pooled Unity control can outlive its managed wrapper. If you change its caption or state, retain the wrapper and original values until you restore them on row reuse or screen close.
- **Button availability.** EFT can calculate button availability separately from click validation. Check both paths when blocking an action. Apply the UI restriction after EFT updates the button so its own restrictions still hold.

## Sending inventory commands

On EFT build 48982 with SPT BE revision `a4cd1c2`, an ordinary queued inventory callback can fire before transmission. The `SendOperationRightNow` completion callback on that build runs after EFT applies `ProfileChanges`. When later code depends on updated inventory, await that completion and check the operation result before reading the inventory. Verify the order in the target build.

To pass a managed command object to this API, serialize it with `System.Text.Json` and parse the JSON with the installation’s interop `Newtonsoft.Json.Linq.JObject.Parse`. Pass the resulting object to `SendOperationRightNow`. A `TaskCompletionSource<IResult>` can expose the callback as a managed task.

## Verifying behavior

- **Patch binding.** If a test host also loads server Harmony, load the compiled client plugin and the installation’s client Harmony in an isolated `AssemblyLoadContext`. Resolve each patch against the installed wrappers, check for a generated native method-pointer field with `GetIl2CppMethodInfoPointerFieldForGeneratedMethod`, and compare hook parameters and result types with the resolved overload. These checks can run offline.
- **Native behavior.** Use the matching `Interop-Assembly-CSharp` export for callable signatures and `Recovered-Assembly-CSharp` to locate candidate callers. Recovered bodies can omit calls or approximate formulas. When behavior depends on a particular call, its order or a formula, inspect the caller in the installed `GameAssembly.dll`. An offline check can detect when a new build changes those instructions. Use a running client to confirm detours fire and to observe Unity UI and native callbacks.
