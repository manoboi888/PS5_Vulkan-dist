#!/usr/bin/env bash
set -euo pipefail

TAG=${1:?Usage: scripts/build_dist.sh <tag>}
ROOT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
WORK_DIR="$ROOT_DIR/work"
DIST_DIR="$ROOT_DIR/dist"
PKG_NAME="ps5-vulkan-radv"
STAGE_DIR="$DIST_DIR/$PKG_NAME"
TARBALL="$DIST_DIR/${PKG_NAME}-${TAG}.tar.xz"

VULKAN_REPO="${PS5_VULKAN_REPO:-https://github.com/mihawk-99/PS5_Vulkan.git}"
MESA_REPO="${PS5_MESA_REPO:-https://github.com/mihawk-99/PS5_Mesa.git}"
SDK_REPO="${PS5_SDK_REPO:-https://github.com/mihawk-99/PS5_PayloadSDK.git}"
VULKAN_REF="${PS5_VULKAN_REF:-main}"
# Optional explicit revisions (full or abbreviated hash, or ref). When set they
# override PS5_Vulkan's own pinned Mesa/SDK revisions; when unset each repo
# defaults to its latest main (Vulkan) / PS5_Vulkan's pin (Mesa, SDK).
VULKAN_INPUT="${PS5_VULKAN_REV:-}"
MESA_INPUT="${PS5_MESA_REV:-}"
SDK_INPUT="${PS5_SDK_REV:-}"

mkdir -p "$WORK_DIR" "$DIST_DIR"

clone_or_update() {
    local url=$1 dest=$2
    if [[ ! -d "$dest/.git" ]]; then
        # A restored cache may have left a non-git skeleton at $dest (e.g.
        # work/PS5_Vulkan/.deps from the native-deps cache). Preserve any
        # .deps tree, clone fresh, then put it back.
        if [[ -d "$dest" && -n "$(ls -A "$dest" 2>/dev/null)" ]]; then
            local stash="${dest}.preclone.$$"
            mv "$dest" "$stash"
            git clone --filter=blob:none "$url" "$dest"
            if [[ -d "$stash/.deps" && ! -e "$dest/.deps" ]]; then
                mv "$stash/.deps" "$dest/.deps"
            fi
            rm -rf "$stash"
        else
            git clone --filter=blob:none "$url" "$dest"
        fi
    else
        git -C "$dest" fetch --prune origin
    fi
}

echo "==> Fetching upstream repositories..."
clone_or_update "$VULKAN_REPO" "$WORK_DIR/PS5_Vulkan"
if [[ -n "$VULKAN_INPUT" ]]; then
    git -C "$WORK_DIR/PS5_Vulkan" checkout --detach "$VULKAN_INPUT"
else
    git -C "$WORK_DIR/PS5_Vulkan" checkout --detach "origin/$VULKAN_REF" 2>/dev/null || \
        git -C "$WORK_DIR/PS5_Vulkan" checkout --detach "$VULKAN_REF"
fi
VULKAN_REV=$(git -C "$WORK_DIR/PS5_Vulkan" rev-parse HEAD)

PINNED_MESA_REV=$(grep -E '^mesa_revision=' "$WORK_DIR/PS5_Vulkan/tools/build-radv.sh" | sed -E 's/.*:-([0-9a-f]+)\}.*/\1/')
PINNED_SDK_REV=$(grep -E '^sdk_revision=' "$WORK_DIR/PS5_Vulkan/tools/setup-native-dependencies.sh" | cut -d= -f2)
[[ $PINNED_MESA_REV =~ ^[0-9a-f]{40}$ ]] || { echo "Failed to parse mesa_revision: $PINNED_MESA_REV" >&2; exit 2; }
[[ $PINNED_SDK_REV =~ ^[0-9a-f]{40}$ ]] || { echo "Failed to parse sdk_revision: $PINNED_SDK_REV" >&2; exit 2; }

# Resolve an explicit input (hash or ref) to a full sha inside its clone;
# empty input falls back to the default supplied as $3.
resolve_in_clone() {
    local dest=$1 input=$2 fallback=$3 rev
    if [[ -z "$input" ]]; then
        printf '%s\n' "$fallback"
        return 0
    fi
    if ! git -C "$dest" cat-file -e "${input}^{commit}" 2>/dev/null; then
        git -C "$dest" fetch --depth 1 origin "$input" >/dev/null 2>&1 || \
            git -C "$dest" fetch --depth 1 origin "$input" || return 1
    fi
    rev=$(git -C "$dest" rev-parse "${input}^{commit}")
    [[ $rev =~ ^[0-9a-f]{40}$ ]] || return 1
    printf '%s\n' "$rev"
}

clone_or_update "$MESA_REPO" "$WORK_DIR/PS5_Mesa"
clone_or_update "$SDK_REPO" "$WORK_DIR/PS5_PayloadSDK"

MESA_REV=$(resolve_in_clone "$WORK_DIR/PS5_Mesa" "$MESA_INPUT" "$PINNED_MESA_REV") || \
    { echo "Failed to resolve PS5_Mesa revision: $MESA_INPUT" >&2; exit 2; }
SDK_REV=$(resolve_in_clone "$WORK_DIR/PS5_PayloadSDK" "$SDK_INPUT" "$PINNED_SDK_REV") || \
    { echo "Failed to resolve PS5_PayloadSDK revision: $SDK_INPUT" >&2; exit 2; }
# MESA_INPUT/SDK_INPUT may name commits not on the fetched branches yet; ensure
# the resolved commits are present before the upstream scripts archive them.
for spec in "$WORK_DIR/PS5_Mesa:$MESA_REV" "$WORK_DIR/PS5_PayloadSDK:$SDK_REV"; do
    dest=${spec%%:*}; rev=${spec#*:}
    git -C "$dest" cat-file -e "${rev}^{commit}" 2>/dev/null || \
        git -C "$dest" fetch --depth 1 origin "$rev" || \
        { echo "Commit $rev not found in $dest" >&2; exit 2; }
done

echo "==> Upstream revisions: PS5_Vulkan=${VULKAN_REV:0:12} PS5_Mesa=${MESA_REV:0:12} PS5_PayloadSDK=${SDK_REV:0:12}"
if [[ "$MESA_REV" != "$PINNED_MESA_REV" || "$SDK_REV" != "$PINNED_SDK_REV" ]]; then
    echo "   (overriding PS5_Vulkan pins: Mesa $PINNED_MESA_REV, SDK $PINNED_SDK_REV)"
fi

echo "==> Setting up PS5_PayloadSDK & native dependencies..."
# Mesa honors PS5_MESA_REVISION; the SDK revision is hardcoded upstream, so
# patch the throwaway worktree copy when an explicit SDK revision is requested.
if [[ "$SDK_REV" != "$PINNED_SDK_REV" ]]; then
    sed -i -E "s/^sdk_revision=.*/sdk_revision=${SDK_REV}/" \
        "$WORK_DIR/PS5_Vulkan/tools/setup-native-dependencies.sh"
    grep -E '^sdk_revision=' "$WORK_DIR/PS5_Vulkan/tools/setup-native-dependencies.sh"
fi
PS5_MESA_REVISION="$MESA_REV" bash "$WORK_DIR/PS5_Vulkan/tools/setup-native-dependencies.sh"

echo "==> Building RADV (release)..."
PS5_MESA_REVISION="$MESA_REV" bash "$WORK_DIR/PS5_Vulkan/tools/build-radv.sh" release

RADV_INSTALL="$WORK_DIR/PS5_Vulkan/.deps/native/radv-release"
SDK_DIR="$WORK_DIR/PS5_Vulkan/.deps/native/ps5-payload-sdk"
RADV_ARCHIVE="$RADV_INSTALL/lib/libvulkan_radeon.ps5.a"
PLATFORM_ARCHIVE="$SDK_DIR/target/lib/libps5platform.a"

[[ -f "$RADV_ARCHIVE" ]] || { echo "Missing $RADV_ARCHIVE" >&2; exit 2; }
[[ -f "$PLATFORM_ARCHIVE" ]] || { echo "Missing $PLATFORM_ARCHIVE" >&2; exit 2; }

echo "==> Localizing radv-local.o..."
LOC_DIR="$WORK_DIR/localize"
mkdir -p "$LOC_DIR"
ld.lld-18 -m elf_x86_64 -r --whole-archive "$RADV_ARCHIVE" -o "$LOC_DIR/radv-whole.o"
llvm-nm-18 -u "$LOC_DIR/radv-whole.o" | awk '$1 == "w" { print ".globl " $2 "\n.set " $2 ", 0" }' > "$LOC_DIR/weak0.s"
"$SDK_DIR/bin/prospero-clang" -c "$LOC_DIR/weak0.s" -o "$LOC_DIR/weak0.o"
ld.lld-18 -m elf_x86_64 -r "$LOC_DIR/radv-whole.o" "$LOC_DIR/weak0.o" -o "$LOC_DIR/radv-whole2.o"
printf '%s\n' vk_icdGetInstanceProcAddr vk_icdNegotiateLoaderICDInterfaceVersion vk_icdGetPhysicalDeviceProcAddr > "$LOC_DIR/keep.txt"
llvm-objcopy-18 --strip-debug --keep-global-symbols="$LOC_DIR/keep.txt" "$LOC_DIR/radv-whole2.o" "$LOC_DIR/radv-local.o"
rm -f "$LOC_DIR/radv-whole.o" "$LOC_DIR/radv-whole2.o"

echo "==> Staging distribution archive..."
rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR/lib" "$STAGE_DIR/include"
cp -f "$RADV_ARCHIVE" "$STAGE_DIR/lib/libvulkan_radeon.ps5.a"
cp -f "$LOC_DIR/radv-local.o" "$STAGE_DIR/lib/radv-local.o"
cp -f "$PLATFORM_ARCHIVE" "$STAGE_DIR/lib/libps5platform.a"
cp -r "$RADV_INSTALL/include/vulkan" "$STAGE_DIR/include/vulkan"
if [[ -d "$RADV_INSTALL/include/vk_video" ]]; then
    cp -r "$RADV_INSTALL/include/vk_video" "$STAGE_DIR/include/vk_video"
fi
cp -r "$SDK_DIR/target/include/ps5platform" "$STAGE_DIR/include/ps5platform"
cp -f "$WORK_DIR/PS5_Vulkan/LICENSE" "$STAGE_DIR/LICENSE"
git -C "$WORK_DIR/PS5_Mesa" show "${MESA_REV}:licenses/MIT" > "$STAGE_DIR/LICENSE.Mesa" 2>/dev/null || \
    cp -f "$WORK_DIR/PS5_Vulkan/NOTICE.md" "$STAGE_DIR/NOTICE.PS5_Vulkan.md"

cat > "$STAGE_DIR/PROVENANCE.txt" <<PROV
release: $TAG
PS5_Vulkan: $VULKAN_REV
PS5_Mesa: $MESA_REV
PS5_PayloadSDK: $SDK_REV
libvulkan_radeon.ps5.a sha256: $(sha256sum "$STAGE_DIR/lib/libvulkan_radeon.ps5.a" | cut -d' ' -f1)
radv-local.o sha256: $(sha256sum "$STAGE_DIR/lib/radv-local.o" | cut -d' ' -f1)
libps5platform.a sha256: $(sha256sum "$STAGE_DIR/lib/libps5platform.a" | cut -d' ' -f1)
PROV
cp -f "$STAGE_DIR/PROVENANCE.txt" "$DIST_DIR/PROVENANCE.txt"

tar -C "$DIST_DIR" -cJf "$TARBALL" "$PKG_NAME"
(cd "$DIST_DIR" && sha256sum "$(basename "$TARBALL")" > "$(basename "$TARBALL").sha256")

cat > "$DIST_DIR/RELEASE_NOTES.md" <<NOTES
Prebuilt PS5 RADV (Mesa 26.2) + \`libps5platform.a\` distribution.

### Upstream Revisions
- \`mihawk-99/PS5_Vulkan\`: \`${VULKAN_REV}\`
- \`mihawk-99/PS5_Mesa\`: \`${MESA_REV}\`
- \`mihawk-99/PS5_PayloadSDK\`: \`${SDK_REV}\`

### SHA-256 Checksums
\`\`\`
$(cat "${TARBALL}.sha256")
\`\`\`

<details>
<summary>PROVENANCE.txt</summary>

\`\`\`
$(cat "$DIST_DIR/PROVENANCE.txt")
\`\`\`

</details>
NOTES

ls -lh "$TARBALL" "${TARBALL}.sha256"
