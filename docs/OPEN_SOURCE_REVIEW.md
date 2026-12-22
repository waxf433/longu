# Open-source component review

Reviewed 2026-12-21, updated 2026-12-23 for Dragonbone. `libsu` remains a candidate; Shizuku API 13.1.5 is now included for Sui/Shizuku authorization and status only (phase F start).

| Project | License | Relevant part | Decision |
| --- | --- | --- | --- |
| [topjohnwu/libsu](https://github.com/topjohnwu/libsu) | Apache-2.0 | Android root shell and root-service APIs | Consider for phase C's explicit Root broker. It is not a policy layer: Dragonbone must still enforce operation previews, per-operation confirmation, path boundaries, cancellation, and the distinction between Root and other identities. If redistributed, include the license and preserve notices; include upstream NOTICE if present in the selected release. |
| [RikkaApps/Shizuku-API](https://github.com/RikkaApps/Shizuku-API) | MIT | Binder/client APIs for Shizuku and Sui | Included as `dev.rikka.shizuku:api:13.1.5` and `provider:13.1.5` for permission request/status only. `ShizukuProvider` initializes Sui automatically; `Sui.init` is not called again. The API can report UID 0 for Root or UID 2000 for shell/ADB; Dragonbone displays the real service UID and never infers Root from a granted Shizuku permission. MIT copyright/license text is preserved at `docs/licenses/Shizuku-API-LICENSE.txt`. No privileged operation is performed yet. |

Both repositories are public and document the above integration areas in their upstream README. Licenses were read from their upstream `LICENSE` files. No third-party implementation code was copied into Dragonbone during this review. Recheck the exact release tag, license, notices, API compatibility, and threat boundary before adding further dependencies. Ubuntu Base rootfs is downloaded by the user at runtime from the official Ubuntu image server, not bundled in the APK; packages inside the rootfs keep their own licenses.

Sources:

- libsu README: https://github.com/topjohnwu/libsu
- libsu license: https://raw.githubusercontent.com/topjohnwu/libsu/master/LICENSE
- Shizuku API README: https://github.com/RikkaApps/Shizuku-API
- Shizuku API license: https://raw.githubusercontent.com/RikkaApps/Shizuku-API/master/LICENSE
