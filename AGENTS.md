# SPT Modding

The following information apply to modding SPT.

## Generals

### SPT

SPT (Single Player Tarkov or Single Player Tushonka) is a modification of the EFT (Escape from Tarkov) game that allows fully local gameplay.

It has its own server, and patches the EFT Unity client.

SPT 4.1 is based on beta versions of EFT.

SPT 5.0 is based on EFT 1.0 and later, which use Unity 6 and IL2CPP.

Mods may have a server component, a client component, or both.

### Fika

Fika is an SPT mod that allows multiplayer. Headless is a specific setup with Fika, where a separate game client running Fika Headless handles raid and bot logic and acts as a host for other clients to connect to.

It can be used for performance reasons, as it allows game hosting (including bot AI) to run in a separate process or computer altogether.

Some mods may require to be installed on the headless too, in particular if they affect in-raid behavior or bots.

Server component of mods should never be installed on the headless, as it has no server that runs.

## Folders and Instances

My instances live in `E:\SPT`:
- `E:\SPT\4.1 Fika` is my main game 4.1 instance.
- My Fika headless game instance lives on another computer on my home network.

I keep installed mod archives in `E:\SPT\Downloads`:
- `E:\SPT\Downloads\Main` for mods installed on the main game instance only.
- `E:\SPT\Downloads\Headless` for mods installed on the headless game instance only.
- `E:\SPT\Downloads\Main+Headless` for mods installed both on the main game and the headless instance.
- `.txt` files may live alongside archives to specify comments on the installation, such as partial installations.

And there may be other folders related to testing BE (Bleeding Edge) versions of SPT.

DO NOT MAKE ANY MODIFICATIONS YOURSELF INTO ANY OF THE FOLDERS ABOVE.
EXCEPTION FOR INSTALLING AND UNINSTALLING THE MOD YOU'RE WORKING ON EXCLUSIVELY WHICH YOU CAN DO FREELY.

My project checkouts live in `$HOME\Projects`. You can make edits in this folder as needed for your work.

My SPT mods and `SPT-Modding` live directly in `Projects\SPT`. Maintained forks live in `Projects\SPT\Forks` and third-party checkouts in `Projects\SPT\References`. FromSoftware projects live in `Projects\FS`.

## Privacy

- Use repository-relative paths in documentation and scripts. Use `$HOME` or `$env:USERPROFILE` when referring to a user profile, and keep machine-specific settings in local files outside the checkout.
- Keep personal names, usernames, email addresses, hostnames, credentials and private game or account data out of examples, fixtures, logs and release files. Use synthetic data for tests.
- Before sharing changes, inspect the diff and new files. For releases, check the archive contents and embedded paths in compiled assemblies, including those bundled inside executables. Map build paths to a neutral prefix when compiling release binaries.

## Investigating

- For EFT base-game code, look in `EFT-Decompiled` beside the local SPT instance folders. Match both the EFT executable's product version and the `-SPT-<version>` suffix. Read the snapshot's `README.md` for source hashes and search examples.
- For SPT 4.1.6 (Fika), use `0.16.9.5-40743-f137e819-SPT-4.1.6`. For SPT 4.1.7, use `0.16.9.5-40743-f137e819-SPT-4.1.7`. Search `Assembly-CSharp-Installed` for the SPT-patched client and `Assembly-CSharp-Original` for the pre-patch assembly.
- For SPT 5.0.0, use `1.3.5.1-48982-6fb17acb-SPT-5.0.0`. Search `Interop-Assembly-CSharp` and `Interop-Assembly-CSharp-firstpass` for types and method signatures. See the snapshot's `README.md` for IL2CPP recovery output and its limitations.
- Avoid unarchiving and/or decompiling other mods unless you have no access to the corresponding source, and ask me before doing it. I don't have access EFT's base game source directly, however I do for all the mods I may have installed.

## SPT 5.0 modding tips

> **Prevent allocations first. Make unavoidable allocations collectible second.** Design client mods for raids where Unity GC, CoreCLR GC or both may be disabled. Minimize recurring allocations on both heaps, especially per frame, per item and per event. See [client allocation priorities](spt-5.0-tips.md#client-allocation-priorities).

> **Memory leak warning.** Before adding or changing client callbacks, coroutines or injected components, read [IL2CPP memory leaks and object lifetimes](spt-5.0-tips.md#il2cpp-memory-leaks-and-object-lifetimes). On Il2CppInterop 1.6.26, managed objects can survive unsubscription, coroutine completion or GameObject destruction and keep players, inventories or screens alive.
>
> Check the [installed Il2CppInterop revision](spt-5.0-tips.md#client-references) before relying on newer fixes. Some injected types still keep strong handles. For suspected leaks, use [HitchScope snapshots](spt-5.0-tips.md#investigating-retention-with-hitchscope).

For build-specific client porting and patching notes, see [SPT 5.0 modding tips](spt-5.0-tips.md).

## Implementation

- **Client patch registration.** Use SPT's `ModulePatch` for client Harmony patches. Override `GetTargetMethod()`, mark static hooks with `[PatchPrefix]`, `[PatchPostfix]`, `[PatchFinalizer]` or `[PatchReverse]` where supported, and enable them through SPT's patch API. On 5.0, prefer `new PatchManager(this, autoPatch: true).EnablePatches()`. Do not register client patches directly with Harmony (`SPT0014`). Harmony helpers such as `AccessTools` and ordering attributes such as `[HarmonyPriority]` are fine.
- **Harmony patch targets.** Prefer a concrete caller or override when a patch must affect only one closed generic instantiation. Mono and IL2CPP can share a native method body across reference-type arguments, so a detour can also intercept sibling instantiations. Check the resolved method and its declaring type, including when looking it up through a concrete subclass. [Harmony guidance on generics](https://harmony.pardeike.net/v2/articles/patching-edgecases.html#generics)
- Follow the project structure and build process of my other mods. See [SPT-Catalogue](../SPT-Catalogue/) for an example.
- **In-raid garbage collection.** Minimize allocations, especially in per-frame code, to reduce GC pressure and stutters. Stock SPT 4.1.7 keeps client GC enabled during raids. The server sets `GigabytesRequiredToDisableGCDuringRaid` to `int.MaxValue` after loading the database. Verify GC behavior on other builds or modded clients before relying on it.
- Do not use LINQ in client mods, at least not in raids.
- Do not use null-coalescing operators on `GameObjects` since it doesn't call the override. Unless you are sure that it's not a GameObject, play it safe.

## Building

- Always build with `./build.ps1`, never `dotnet build` directly, because `build.ps1` supplies required arguments like `SPTPath`.
- Only build with `-Install` options when installing the build into the game folder is desired.
- Windows/PowerShell only. Python is NOT installed, so write any helper or verification scripts in PowerShell.

## Optional dependencies & load safety

- Never reference optional-mod types in fields, signatures or class layouts of the main assembly. Use reflection or a separate DLL loaded conditionally.
- Avoid depending on private methods of other mods. It is more acceptable for EFT's base game code, or SPT itself.
- Remember Fika headless hosts: spawn and raid logic may run on the headless client, not the player's client.

## How to work with me

- Prefer simple fixes, with less new classes, flags, factories, harmony patches, timeouts or watchers unless clearly needed. Propose simpler alternatives first.
- Find the root cause before adding a workaround.
- Don't change gameplay behavior, perf characteristics or unrelated code paths as a side effect of a fix. Ask first.
- Do not `git add`/stage or commit anything unless I explicitly ask. When staging partially, make sure the staged tree still builds.

## Logs & testing

- BepInEx/SPT logs may be overwritten each game launch.