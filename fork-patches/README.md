# Fork patches

`.github/workflows/build-nightly-source.yml` builds the IPA from the Madeira Nightly 0.2.181 source that
camhoc published with that release, and applies the patches in this folder to it first (in file order, with
`git apply`). They were written against that source and checked to apply to it.

- `0001-low-memory-pill-and-headroom.patch`: the LOW MEM pill in the overlay, which measures its headroom with
  `os_proc_available_memory()`.
- `0002-anticheat-warnings.patch`: a warning for games with EA's anti-cheat (the EA tab and Game details),
  found by the game's own files, and a note for games with BattlEye or Easy Anti-Cheat.
