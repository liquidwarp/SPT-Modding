# SPT 5.0 modding tips

Keep notes that apply across mods here. Build hashes, patch targets and test cases belong in the relevant mod’s port notes.

## Building a client plugin

On BE build 48982, client plugins target `net10.0` and start in `BasePlugin.Load()`. Reference the selected installation’s loader assemblies in `BepInEx/core` and game wrappers in `BepInEx/interop`. Two SPT revisions can share an EFT build and still ship different wrappers.

## Patching IL2CPP code

- Check the generated wrapper for the exact overload, argument names and types, and return type. A native field may appear as a property. If an enum argument gets boxed twice, look for a caller that takes the concrete type.
- Match EFT’s task and collection types at the hook boundary. Use SPT’s conversion helpers when crossing into managed code or returning a result to EFT. Resume on Unity’s main thread before touching Unity objects.
- Different managed wrappers can represent the same native object. When identity matters, check for null and compare native pointers.

## Verifying behavior

Offline tests can resolve the compiled plugin’s patch targets against the installed wrappers and exercise managed logic. When behavior depends on which method EFT calls, callback order or a recovered formula, check the matching native binary. A wrapper can exist even when the game takes another path. Use a running client to confirm detours fire and to observe Unity UI and native callbacks.
