# Fork patches

`.github/workflows/build-nightly-source.yml` builds the IPA from the Madeira Nightly 0.2.189 source (the zip is the release `source-0.2.189` of this fork, shared by camhoc) and applies the patches in this folder first, in file order, with `git apply`. They were written against that source and checked to apply to it.

- `0001-memory-headroom.patch`: the overlay's LOW MEM pill and memory colours measure their headroom with `os_proc_available_memory()` (the fixed 4096 MB stays as the fallback).
- `0002-anticheat-by-files.patch`: a game's EA anti-cheat is also found by its installed files (`AntiCheatFiles`), and Game details shows a note for any game with EA's anti-cheat, BattlEye or Easy Anti-Cheat.
- `0003-dxmt-arm64ec-allow-multiple-definition.patch`: lets the arm64ec DXMT link accept the `__icall_helper_arm64ec` that both llvm-mingw and Wine's libwinecrt0 define.

The LOW MEM pill, the EA table and their settings (`env.MADEIRA_LOW_MEM_PILL`, `env.MADEIRA_EA_ANTICHEAT_WARNING`) are camhoc's own code in this source.
