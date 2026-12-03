# SPT 5.0 modding tips

## Building a client plugin

On BE build 48982, client plugins target `net10.0` and start in `BepInEx.Unity.IL2CPP.BasePlugin.Load()`. Reference the loader assemblies in `BepInEx/core` and the generated game wrappers in `BepInEx/interop` from the target installation. Two SPT revisions can share an EFT build and still ship different wrappers.

- **SPT helpers.** Reference the assemblies you use, such as `SPTushonka.Reflection.dll` and `SPTushonka.Common.dll`, from `BepInEx/plugins/sptushonka`. Use `BepInDependency` to declare a runtime dependency on `com.sptushonka.custom` when your plugin requires it. When your plugin initializes SPT’s main-thread dispatcher, call `SPTushonka.Reflection.Il2Cpp.MainThread.Install(this)` in `Load()`.
- **Unity components.** Register custom types before enabling patches that use them. Use `ClassInjector.RegisterTypeInIl2Cpp<T>()` for individual types, or SPT’s `Il2CppInjection.RegisterAll(typeof(Plugin).Assembly, Log)` for assembly-wide registration, substituting your plugin’s entry type. Give each injected `MonoBehaviour` an `IntPtr` constructor that forwards the pointer to its base class. When a `GameObject` constructor takes component types, pass `Il2CppType.Of<T>()`.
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

When a generated property returns an IL2CPP interface, C# `is` and `as` inspect the managed wrapper. An interface proxy can therefore fail a concrete screen check even when the native object has that type. For example, to identify the live Modding editor from a dropdown, use `((Il2CppObjectBase)itemContext.ModdingSelectionContext)?.TryCast<WeaponModdingScreen>()`. A successful cast gives you the typed wrapper. The same issue can arise when reading `CurrentScreenController`.

## Patching IL2CPP code

- **Hook signatures.** Check the generated wrapper for the exact overload, argument names and types, and return type. When a native field appears as a wrapper property, read it through `__instance` in place of Harmony’s `___field` injection or `AccessTools.FieldRefAccess`. A constructor can take `Il2CppReferenceArray<T>` and `Il2CppSystem.Action`. For a native nullable result, assign `new Il2CppSystem.Nullable<T>()` to `__result` to return an empty value. If an enum argument gets boxed twice, look for a caller that takes the concrete enum type.
- **Async hooks.** A postfix on a task-returning method runs when the method returns its task. If your hook needs the completed operation, capture the native `__result` and await `__result.AsManaged()` in a managed helper. To return a managed task to EFT, use `.ToIl2Cpp()`. These conversions are available in `SPTushonka.Reflection.Il2Cpp`.
- **Collection inputs and outputs.** Use `.ToIl2CppList()` for a managed sequence that EFT will read. When EFT fills or mutates a list, pass an `Il2CppSystem.Collections.Generic.List<T>` and read back that same instance. Converting a managed list at the call site creates a separate destination. For a repeated `NonAlloc` call, keep a reusable native list and clear it as required by the API.
- **Native event handlers.** When an event expects an existing game method as its handler, bind the native target and method with `Il2CppSystem.Delegate.CreateDelegate(Il2CppType.Of<Il2CppSystem.Action>(), target, methodName)` and cast to the expected delegate type. Match the signature and retain the delegate for unsubscription. A fresh forwarding lambda has its own identity.
- **Cleanup callbacks.** On EFT build 48982 with SPT BE revision `a4cd1c2`, use `lifetime.AddDisposable(destroy: Close)` for a profile or UI cleanup callback. The named argument selects the action overload, which converts the managed delegate to `Il2CppSystem.Action`. A positional lambda or method group can compile as `AddDisposable<System.Action>` and throw a `TypeInitializationException` in `MethodInfoStoreGeneric_AddDisposable` as soon as the hook registers it. To verify offline, inspect the call in the compiled plugin with ILSpy or Mono.Cecil. It should target `AddDisposable(System.Action)` for this example.
- **Shared methods.** Unrelated property setters can share one native body. Search the recovered methods for the target’s relative virtual address (RVA) before detouring a setter. For subscriptions tied to an object’s lifetime, choose a lifecycle method with its own body and unsubscribe on disposal.
- **Virtual dispatch in Modding.** On EFT build 48982 (SPT BE `a4cd1c2`), the interop wrapper for `WeaponModdingManipulation.Select` reports `CallerCount(0)`. The native `ItemObserveScreen.IsActive` and `ToggleSelection` handlers inline the public `DropdownManipulation.SelectCheck` and three-argument `Select` helpers and call the override through the same virtual slot. A Harmony patch can bind to either helper and miss both UI paths. To intercept live fitting, patch `WeaponModdingManipulation.Select(Item, Slot, bool simulate, out Error)`. Hover passes `simulate = true` and click passes `false`. Keep simulation free of inventory changes and recheck fit before issuing an item on click. On another build, inspect both handlers for an indirect call through the method table of the selector.
- **Caller scope.** If the native caller inlines a helper, inspect which lower-level method it calls. When only one synchronous caller should see a change, its prefix can save the previous context in `__state` and set a thread-local context. Have the lower-level hook check that context and the relevant instance. Restore the previous value in the caller’s finalizer so nested calls and exceptions leave the scope intact.
- **Pooled controls.** A pooled Unity control can outlive its managed wrapper. If you change its caption or state, retain the wrapper and original values until you restore them on row reuse or screen close.
- **Button availability.** EFT can calculate button availability separately from click validation. Check both paths when blocking an action. Apply the UI restriction after EFT updates the button so its own restrictions still hold.

## Threads, cancellation and coroutines

- **Worker threads.** For a thread-safe operation that calls IL2CPP from a managed worker, such as native serialization, scope `using var attachment = MainThread.AttachToIl2Cpp();` to the synchronous native call. Keep that scope on one thread. For UI updates or other Unity main-thread work, dispatch the operation with `MainThread.Post(...)`. Attaching a worker leaves the code running on that worker.
- **Object lifetime.** When managed async work should end with its Unity component, bridge the native `destroyCancellationToken` by registering a managed `CancellationTokenSource.Cancel` callback. Pass the source’s token to the work and dispose the registration and source when the operation finishes. For a managed `IEnumerator` coroutine, convert the iterator at the Unity call site with `StartCoroutine(routine.ToIl2Cpp())`.

## Identifying loose inventory items

A loose attachment and one fitted to a stashed weapon both satisfy `item.IsChildOf(stash)`. To count loose stash spares, also require `item.CurrentAddress?.TryCast<GridItemAddress>() != null`. This includes a spare inside a case in the stash. A fitted attachment has a `SlotItemAddress`. Its `Slot` identifies the specific mount, even when several mounts accept the same template. Selecting that fitted item in live Modding moves the existing copy.

## Sending inventory commands

On EFT build 48982 with SPT BE revision `a4cd1c2`, an ordinary queued inventory callback can fire before transmission. The `SendOperationRightNow` completion callback on that build runs after EFT applies `ProfileChanges`. When later code depends on updated inventory, await that completion and check the operation result before reading the inventory. Verify the order in the target build.

**Tracing a rejected move.** If an inventory error appears when a screen closes, open `Logs/log_*/` for that session and match the timestamp in `backend_000.log` to the failed command batch in `backend_queue_000.log`. Check the first move's `item`, destination slot and `fromOwner`. SPT can report error 228 (“Unable to edit a traders item”) when the item ID is missing from the source inventory. In Catalogue's MPX case, the move into `mod_scope` carried a client-only preview ID and Catalogue's synthetic `HideoutProduction` owner. A preview can pass EFT's fit simulation. For the actual move, use the item ID confirmed in the player's inventory.

Two payload forms are useful at this boundary.

- **Managed command data.** Serialize the command with `System.Text.Json`, then parse it with the installation’s interop `Newtonsoft.Json.Linq.JObject.Parse`. Pass the resulting object to `SendOperationRightNow`.
- **Typed command.** An injected `CommandWithOwner` subclass can be passed directly. Provide an `IntPtr` constructor for wrapping an existing native instance. For creation with managed `new`, use `ClassInjector.DerivedConstructorPointer<T>()`, call `DerivedConstructorBody(this)`, then invoke the required native base constructor with `ClassInjector.InvokeBaseConstructor<CommandWithOwner>(this)`. Check the serialized field names and values against the server’s expected payload.

Either form can handle the `IResult` callback directly or expose it as a managed task through `TaskCompletionSource<IResult>`.

## Verifying behavior

- **Patch binding.** If a test host also loads server Harmony, load the compiled client plugin and the installation’s client Harmony in an isolated `AssemblyLoadContext`. Resolve each patch against the installed wrappers, check for a generated native method-pointer field with `GetIl2CppMethodInfoPointerFieldForGeneratedMethod`, and compare hook parameters and result types with the resolved overload. These checks can run offline.
- **Native behavior.** Use the matching `Interop-Assembly-CSharp` export for callable signatures and `Recovered-Assembly-CSharp` to locate candidate callers. Recovered bodies can omit calls or approximate formulas. When behavior depends on a particular call, its order or a formula, inspect the caller in the installed `GameAssembly.dll`. An offline check can detect when a new build changes those instructions. Use a running client to confirm detours fire and to observe Unity UI and native callbacks.
