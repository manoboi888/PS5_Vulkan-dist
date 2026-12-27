# PS5_Vulkan-dist

Automated prebuilt distribution of **RADV (Mesa 26.2 with PS5 winsys & VideoOut WSI)** and **`libps5platform.a`** for PlayStation 5 homebrew projects, built periodically from upstream:

- [mihawk-99/PS5_Vulkan](https://github.com/mihawk-99/PS5_Vulkan) (GPL-3.0-or-later)
- [mihawk-99/PS5_Mesa](https://github.com/mihawk-99/PS5_Mesa) (MIT)
- [mihawk-99/PS5_PayloadSDK](https://github.com/mihawk-99/PS5_PayloadSDK) (GPL-3.0)

Build conventions and linking layout follow [mihawk-99/PS5_VulkanTemplate](https://github.com/mihawk-99/PS5_VulkanTemplate).

## Release Naming

Each release tag and name uses `<YYYYMMDD>-<vulkan>-<mesa>-<sdk>`, where `<YYYYMMDD>` is the UTC build date and each of `<vulkan>`, `<mesa>`, `<sdk>` is the 7-character short commit hash of, respectively, `mihawk-99/PS5_Vulkan`, `mihawk-99/PS5_Mesa`, and `mihawk-99/PS5_PayloadSDK` revisions used for the build. Example: `20261227-7f492b4-1ba9874-b83202b`.

The daily scheduled run resolves the latest `PS5_Vulkan` `main` together with the Mesa and PayloadSDK revisions pinned inside that commit, and is skipped when a release for that exact triple already exists.

### Manual / pinned builds

Dispatch the workflow manually (**Actions → Build and Release PS5_Vulkan-dist → Run workflow**) and fill any combination of `vulkan_commit`, `mesa_commit`, `sdk_commit` (full or abbreviated hash, or a branch/tag ref). Resolution rules:

- `vulkan_commit` empty → latest `PS5_Vulkan` `main`
- `mesa_commit` / `sdk_commit` empty → the revision pinned inside the resolved `PS5_Vulkan` commit (`mesa_revision` in `tools/build-radv.sh`, `sdk_revision` in `tools/setup-native-dependencies.sh`)
- Any field filled in overrides that default — an explicit Mesa/SDK commit overrides the pin from `PS5_Vulkan`

Set `force` to rebuild even when a release for the resolved triple already exists.

Via `gh`:

- Scheduled behaviour (latest Vulkan + its pins): `gh workflow run build-release.yml -R manoboi888/PS5_Vulkan-dist`
- Fully pinned triple: `gh workflow run build-release.yml -R manoboi888/PS5_Vulkan-dist -f vulkan_commit=<hash> -f mesa_commit=<hash> -f sdk_commit=<hash>`
- Override one pin only: `gh workflow run build-release.yml -R manoboi888/PS5_Vulkan-dist -f mesa_commit=<hash>`

The same overrides work locally: `PS5_VULKAN_REV=… PS5_MESA_REV=… PS5_SDK_REV=… bash scripts/build_dist.sh <tag>`. When unset locally, `PS5_Vulkan` defaults to `main` and Mesa/SDK fall back to the revisions pinned inside that `PS5_Vulkan` commit; the hosted workflow always passes resolved full hashes. Releases before this naming change used `<YYYYMMDD>-<vulkan>` only.

## Archive Contents (`ps5-vulkan-radv-<tag>.tar.xz`)

- `lib/libvulkan_radeon.ps5.a` — static RADV + ACO + NIR + Mesa Vulkan runtime (`release` build, `-Db_ndebug=true`)
- `lib/radv-local.o` — localized relocatable object (unresolved weak symbols nulled; only `vk_icdGetInstanceProcAddr`, `vk_icdNegotiateLoaderICDInterfaceVersion`, and `vk_icdGetPhysicalDeviceProcAddr` exported)
- `lib/libps5platform.a` — PS5 platform layer from `mihawk-99/PS5_PayloadSDK`
- `include/vulkan/`, `include/vk_video/`, `include/ps5platform/` — matching headers
- `PROVENANCE.txt` — exact upstream commit hashes (`PS5_Vulkan`, `PS5_Mesa`, `PS5_PayloadSDK`) and SHA-256 checksums of every shipped binary
- `LICENSE` (`PS5_Vulkan` GPL-3.0) and `LICENSE.Mesa` (`PS5_Mesa` MIT)
