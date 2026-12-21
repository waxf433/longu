# Open-source component review

Reviewed 2026-12-21 for Dragonbone. These are candidates for later capability stages; neither is included in the phase A dependency graph.

| Project | License | Relevant part | Decision |
| --- | --- | --- | --- |
| [topjohnwu/libsu](https://github.com/topjohnwu/libsu) | Apache-2.0 | Android root shell and root-service APIs | Consider for phase C's explicit Root broker. It is not a policy layer: Dragonbone must still enforce operation previews, per-operation confirmation, path boundaries, cancellation, and the distinction between Root and other identities. If redistributed, include the license and preserve notices; include upstream NOTICE if present in the selected release. |
| [RikkaApps/Shizuku-API](https://github.com/RikkaApps/Shizuku-API) | MIT | Binder/client APIs for Shizuku and Sui | Consider for phase F. The API can report UID 0 for Root or UID 2000 for shell/ADB; Dragonbone must display the real identity and never infer Root from a granted Shizuku permission. Preserve the MIT copyright and license text when distributing. |

Both repositories are public and document the above integration areas in their upstream README. Licenses were read from their upstream `LICENSE` files. No third-party implementation code was copied into Dragonbone during this review. Recheck the exact release tag, license, notices, API compatibility, and threat boundary before adding either dependency.

Sources:

- libsu README: https://github.com/topjohnwu/libsu
- libsu license: https://raw.githubusercontent.com/topjohnwu/libsu/master/LICENSE
- Shizuku API README: https://github.com/RikkaApps/Shizuku-API
- Shizuku API license: https://raw.githubusercontent.com/RikkaApps/Shizuku-API/master/LICENSE
