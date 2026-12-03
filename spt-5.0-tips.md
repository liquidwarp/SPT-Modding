# SPT 5.0 modding tips

Keep notes that apply across mods here. Build hashes, patch targets and test cases belong in the relevant mod’s port notes.

## Building a client plugin

On BE build 48982, client plugins target `net10.0` and start in `BasePlugin.Load()`. Reference the selected installation’s loader assemblies in `BepInEx/core` and game wrappers in `BepInEx/interop`. Two SPT revisions can share an EFT build and still ship different wrappers.

## Patching IL2CPP code

- Check the generated wrapper for the exact overload, argument names and types, and return type. A native field may appear as a property. If an enum argument gets boxed twice, look for a caller that takes the concrete type.
- Match EFT’s task and collection types at the hook boundary. Use SPT’s conversion helpers when crossing into managed code or returning a result to EFT. Resume on Unity’s main thread before touching Unity objects.
- Different managed wrappers can represent the same native object. When identity matters, check for null and compare native pointers.
- Unrelated property setters can share one native body. Search the recovered methods for the target RVA before detouring a setter. For profile subscriptions, hook a lifecycle method with its own body and unsubscribe on profile disposal.
- A pooled Unity control can outlive its managed wrapper. If you change its caption or state, retain the wrapper and original values until you restore them on row reuse or screen close.
- EFT can calculate button availability separately from click validation. Check both paths when blocking an action. Apply the UI restriction after EFT updates the button so native restrictions still hold.

## Verifying behavior

Offline tests can resolve the compiled plugin’s patch targets against the installed wrappers and exercise managed logic. When behavior depends on which method EFT calls, callback order or a recovered formula, check the matching native binary. A native caller can inline a helper. Inspect the caller in GameAssembly.dll and add an offline check for the call your hook relies on. Use a running client to confirm detours fire and to observe Unity UI and native callbacks.
