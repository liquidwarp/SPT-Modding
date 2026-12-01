# SPT 5.0 modding tips

## BE build 48982

- **Client plugins.** Target `net10.0` and initialize in `BepInEx.Unity.IL2CPP.BasePlugin.Load()`. Reference loader assemblies from `BepInEx/core` and game wrappers from `BepInEx/interop`.
- **Boxed enums.** A Harmony hook on a method taking `Il2CppSystem.Enum` can box the argument twice and trigger `Unexpected id type`. Prefer patching a caller with a concrete parameter type. For attribute icons, that caller is `CompactCharacteristicPanel.Show(ItemAttribute, ...)`.
