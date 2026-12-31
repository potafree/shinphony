# Cross-platform core engine map

The engine inventory records the canonical native implementations and their Android entry points. Shared-source targets compile directly from the iOS package tree. Shared-binary targets package architecture-specific builds of the pinned native engine. Platform-native-equivalent targets retain platform implementations under common behavior and performance contracts.

| Engine | Sharing | iOS | Android | Validation |
|---|---|---|---|---|
| Ghostty VT | Shared binary | GhosttyVT | :native:ghostty-vt | 4 MiB ANSI feed throughput |
| Rex snapshot | Shared binary | RexSnapshot | :native:rex | Snapshot fixture decode |
| libssh2 / OpenSSL | Shared binary | ShinSSH | :native:ssh | Native version and channel contracts |
| MD4C Markdown | Shared source | ShinMarkdown/CMarkdown | :native:markdown | 150 KiB guide ≤ 4 ms and dense ≤ 8 ms mean |
| CMermaid (C99) | Shared source | ShinMarkdown/CMermaid | :native:markdown | 120 nodes ≤ 3 ms and 600 nodes ≤ 10 ms median |
| CHcMessage | Shared source | ShinHcFormat/CHcMessage | :native:markdown | Scanner work ≤ 4 × malformed input bytes |
| Terminal GPU renderer | Platform native equivalent | TerminalRenderer | :native:terminal-gl | Frame and idle contracts |
| Remote screen codec and UDP | Platform native equivalent | ScreenUI | :native:screen-codec, :core:screen-proto | UDP crypto and Reed-Solomon FEC throughput |
| Mosh and E2E crypto | Platform native equivalent | ShinMosh | :core:mosh | 10,000 AES-128-OCB3 round trips |

The Markdown JNI library compiles MD4C, CMermaid and CHcMessage as C99, with no C++ runtime dependency.

[engine-map.json](engine-map.json) contains exact source, CMake and test anchors. Where an existing engine has a correctness test but no paired timing benchmark, the entry records the existing test and pending timing baseline.

Run `python3 tool/check_maps.py` after changing either platform's native targets. The validator discovers native C/C++ targets and Android modules, rejects unregistered targets, checks each shared compilation unit against disk and the Android CMake source list, and resolves both platforms' benchmark anchors. Adding an engine or moving its source requires a matching update to this inventory and the engine's acceptance tests.
