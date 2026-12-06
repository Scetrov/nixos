#!/usr/bin/env bash
set -euo pipefail

DRY_RUN=false
SAFE_MODE=false
INCLUDE_VOLUMES=false

usage() {
  cat <<'EOF'
Usage: scripts/cleanup-disk.sh [OPTIONS]

Interactive disk cleanup script for bullit. Prompts [y/N] before each step by
default and reports space reclaimed at the end.

Options:
  --dry-run          Show what would be cleaned without deleting anything.
  --safe             Auto-approve low-risk cleanups (Podman images/containers,
                     Nix GC + optimise, stale /tmp dirs, JetBrains leftovers,
                     rebuildable package/build caches, coredumps, journald).
                     Skips optional items (validation dirs, toolchains,
                     nixpkgs, sui-debug, Podman build containers, and Podman volumes).
  --include-volumes  When used with --safe, also prune unused Podman volumes.
  -h, --help         Show this help message.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      DRY_RUN=true
      ;;
    --safe)
      SAFE_MODE=true
      ;;
    --include-volumes)
      INCLUDE_VOLUMES=true
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

if [[ "${EUID}" -eq 0 ]]; then
  echo "Run this script as your regular user (not root). It uses sudo only where needed." >&2
  exit 1
fi

df_used_kb() {
  df -Pk / | awk 'NR==2 {print $3}'
}

human_size() {
  local path="$1"
  if [[ -e "$path" || -L "$path" ]]; then
    du -sh "$path" 2>/dev/null | awk '{print $1}'
  else
    echo "0"
  fi
}

confirm() {
  local prompt="$1"
  local tier="${2:-safe}" # safe | optional

  if [[ "$DRY_RUN" == true ]]; then
    if [[ "$SAFE_MODE" == true && "$tier" == "optional" ]]; then
      echo "[dry-run/skip] $prompt"
      return 1
    fi
    echo "[dry-run] Would run: $prompt"
    return 0
  fi

  if [[ "$SAFE_MODE" == true ]]; then
    if [[ "$tier" == "safe" ]]; then
      echo "==> [auto] $prompt"
      return 0
    else
      echo "==> [skip in --safe] $prompt"
      return 1
    fi
  fi

  local reply=""
  read -r -p "$prompt [y/N] " reply
  [[ "$reply" =~ ^[Yy]$ ]]
}

run_cmd() {
  if [[ "$DRY_RUN" == true ]]; then
    printf '    [dry-run] %q' "$1"
    shift
    for arg in "$@"; do
      printf ' %q' "$arg"
    done
    printf '\n'
    return 0
  fi
  "$@"
}

rm_paths() {
  local existing=()
  local p
  for p in "$@"; do
    if [[ -n "$p" && "$p" != "/" && "$p" != "$HOME" && ( -e "$p" || -L "$p" ) ]]; then
      existing+=("$p")
    fi
  done
  if [[ ${#existing[@]} -eq 0 ]]; then
    echo "    (nothing present to remove)"
    return 0
  fi
  run_cmd rm -rf -- "${existing[@]}"
}

echo "================================================================"
echo " Disk usage before cleanup:"
df -h /
echo "================================================================"
BEFORE_KB="$(df_used_kb)"

# ------------------------------------------------------------------
# 1. Rootless Podman (~136 GB)
# ------------------------------------------------------------------
echo
echo "=== 1. Rootless Podman ==="
if command -v podman >/dev/null 2>&1; then
  podman system df || true
  if confirm "Prune all unused rootless Podman images and stopped containers?" safe; then
    prune_args=(-af)
    ext_build_count="$({ podman ps -a --external --format '{{.State}} {{.Command}}' 2>/dev/null || true; } | awk '$1 == "storage" && $2 == "buildah" { n++ } END { print n + 0 }')"
    if [[ "$ext_build_count" -gt 0 ]]; then
      echo "Found ${ext_build_count} leftover external Podman/Buildah build container(s) that may pin unused images."
      if confirm "Also remove leftover Podman/Buildah build containers (--build; only when no build is running)?" optional; then
        prune_args+=(--build)
      fi
    fi
    if ! run_cmd podman system prune "${prune_args[@]}"; then
      echo "    [warn] podman system prune reported errors (often images pinned by external buildah containers)." >&2
      echo "    [warn] Inspect with 'podman ps -a --external' or rerun interactively; continuing cleanup." >&2
    fi
  fi

  vol_tier="optional"
  if [[ "$INCLUDE_VOLUMES" == true ]]; then
    vol_tier="safe"
  fi
  if confirm "Prune unused rootless Podman volumes (reapers-*, anonymous volumes)?" "$vol_tier"; then
    if ! run_cmd podman volume prune -f; then
      echo "    [warn] podman volume prune reported errors; continuing cleanup." >&2
    fi
  fi
else
  echo "podman not found; skipping."
fi

# ------------------------------------------------------------------
# 2. Nix store & GC roots (~61+ GiB + deduplication)
# ------------------------------------------------------------------
echo
echo "=== 2. Nix Store & GC Roots ==="
if [[ -L "$HOME/nixup/image" ]]; then
  if confirm "Remove old NixOS 24.11 ISO GC root symlink ($HOME/nixup/image, ~6 GiB closure)?" safe; then
    run_cmd rm -f -- "$HOME/nixup/image"
  fi
fi

if confirm "Delete old NixOS generations & run Nix garbage collection (sudo nix-collect-garbage -d)?" safe; then
  run_cmd sudo nix-collect-garbage -d
  # Refresh systemd-boot entries so deleted generations disappear from the boot menu.
  if [[ -x /run/current-system/bin/switch-to-configuration ]]; then
    run_cmd sudo /run/current-system/bin/switch-to-configuration boot
  fi
fi

if confirm "Hard-link duplicate files in /nix/store (sudo nix-store --optimise; can take several minutes)?" safe; then
  run_cmd sudo nix-store --optimise
fi

# ------------------------------------------------------------------
# 3. Stale /tmp directories (~19 GB)
# ------------------------------------------------------------------
echo
echo "=== 3. Stale /tmp Directories ==="
shopt -s nullglob
TMP_CANDIDATES=(
  /tmp/sui-lane-fixtures.*
  /tmp/sui-baseline-checkout.*
  /tmp/sui-plan-format.*
  /tmp/ra-integrated-*
  /tmp/reapers-ci
  /tmp/reapers-login-validation-*
  /tmp/reapers-main-merge-*
  /tmp/reapers-release-fixes-*
  /tmp/reapers-validation-*
)
shopt -u nullglob

OWNED_TMP=()
for p in "${TMP_CANDIDATES[@]}"; do
  if [[ -O "$p" ]]; then
    OWNED_TMP+=("$p")
  fi
done

if [[ ${#OWNED_TMP[@]} -gt 0 ]]; then
  echo "Found user-owned temporary directories in /tmp:"
  du -sh -- "${OWNED_TMP[@]}" 2>/dev/null || true
  if confirm "Remove these stale /tmp directories?" safe; then
    rm_paths "${OWNED_TMP[@]}"
  fi
else
  echo "No matching stale /tmp directories found."
fi

# ------------------------------------------------------------------
# 4. Leftover JetBrains Rider data (~12.5 GB)
# ------------------------------------------------------------------
echo
echo "=== 4. Leftover JetBrains Data (Rider removed) ==="
JB_PATHS=(
  "$HOME/.cache/JetBrains"
  "$HOME/.local/share/JetBrains"
  "$HOME/.config/JetBrains"
)
JB_PRESENT=()
for p in "${JB_PATHS[@]}"; do
  [[ -e "$p" ]] && JB_PRESENT+=("$p")
done

if [[ ${#JB_PRESENT[@]} -gt 0 ]]; then
  du -sh -- "${JB_PRESENT[@]}" 2>/dev/null || true
  if confirm "Remove leftover JetBrains cache/data/config directories?" safe; then
    rm_paths "${JB_PRESENT[@]}"
  fi
else
  echo "No JetBrains directories found."
fi

# ------------------------------------------------------------------
# 5. Package Manager & Build Caches
# ------------------------------------------------------------------
echo
echo "=== 5. Package Manager & Build Caches ==="

if [[ -d "$HOME/.nuget/packages" || -d "$HOME/.local/share/NuGet" ]]; then
  echo "NuGet caches: ~/.nuget/packages ($(human_size "$HOME/.nuget/packages")), ~/.local/share/NuGet ($(human_size "$HOME/.local/share/NuGet"))"
  if confirm "Clear all NuGet caches (packages + HTTP cache)?" safe; then
    if command -v dotnet >/dev/null 2>&1; then
      run_cmd dotnet nuget locals all --clear
    else
      rm_paths "$HOME/.nuget/packages" "$HOME/.local/share/NuGet"
    fi
  fi
fi

RUST_TARGETS=(
  "$HOME/source/evefrontier-rs/target"
  "$HOME/source/void-eid/src/backend/target"
)
RUST_PRESENT=()
for p in "${RUST_TARGETS[@]}"; do
  [[ -d "$p" ]] && RUST_PRESENT+=("$p")
done
if [[ ${#RUST_PRESENT[@]} -gt 0 ]]; then
  du -sh -- "${RUST_PRESENT[@]}" 2>/dev/null || true
  if confirm "Remove large Rust target/ build directories?" safe; then
    rm_paths "${RUST_PRESENT[@]}"
  fi
fi

if [[ -d "$HOME/.npm" ]]; then
  echo "npm cache: ~/.npm ($(human_size "$HOME/.npm"))"
  if confirm "Clean npm cache (~/.npm/_cacache and ~/.npm/_npx)?" safe; then
    if command -v npm >/dev/null 2>&1; then
      run_cmd npm cache clean --force
    fi
    rm_paths "$HOME/.npm/_npx"
  fi
fi

if [[ -d "$HOME/.local/share/pnpm" || -d "$HOME/.cache/pnpm" ]]; then
  echo "pnpm store/cache: ~/.local/share/pnpm ($(human_size "$HOME/.local/share/pnpm")), ~/.cache/pnpm ($(human_size "$HOME/.cache/pnpm"))"
  if confirm "Prune unused pnpm store packages and cache?" safe; then
    if command -v pnpm >/dev/null 2>&1; then
      run_cmd pnpm store prune
    fi
    rm_paths "$HOME/.cache/pnpm"
  fi
fi

if [[ -d "$HOME/.bun/install" ]]; then
  echo "Bun cache: ~/.bun/install ($(human_size "$HOME/.bun/install"))"
  if confirm "Clear Bun install cache?" safe; then
    if command -v bun >/dev/null 2>&1; then
      run_cmd bun pm cache rm
    else
      rm_paths "$HOME/.bun/install/cache"
    fi
  fi
fi

BROWSER_CACHES=(
  "$HOME/.cache/ms-playwright"
  "$HOME/.cache/ms-playwright-go"
  "$HOME/.cache/Cypress"
  "$HOME/.cache/puppeteer"
  "$HOME/.cache/BraveSoftware"
  "$HOME/.cache/mozilla"
  "$HOME/.cache/chromium"
  "$HOME/.cache/chromium-headless"
)
BROWSER_PRESENT=()
for p in "${BROWSER_CACHES[@]}"; do
  [[ -d "$p" ]] && BROWSER_PRESENT+=("$p")
done
if [[ ${#BROWSER_PRESENT[@]} -gt 0 ]]; then
  du -sh -- "${BROWSER_PRESENT[@]}" 2>/dev/null || true
  if confirm "Clear headless test browser (Playwright/Cypress/Puppeteer) and web browser caches?" safe; then
    rm_paths "${BROWSER_PRESENT[@]}"
  fi
fi

if [[ -d "$HOME/go/pkg" || -d "$HOME/.cache/go-build" ]]; then
  echo "Go caches: ~/go/pkg ($(human_size "$HOME/go/pkg")), ~/.cache/go-build ($(human_size "$HOME/.cache/go-build"))"
  if confirm "Clean Go build and module caches (go clean -cache -modcache)?" safe; then
    if command -v go >/dev/null 2>&1; then
      run_cmd go clean -cache -modcache
    else
      rm_paths "$HOME/.cache/go-build"
    fi
  fi
fi

if [[ -d "$HOME/.local/share/Trash" ]]; then
  echo "Trash: ~/.local/share/Trash ($(human_size "$HOME/.local/share/Trash"))"
  if confirm "Empty user Trash?" safe; then
    rm_paths "$HOME/.local/share/Trash/files" "$HOME/.local/share/Trash/info"
    run_cmd mkdir -p "$HOME/.local/share/Trash/files" "$HOME/.local/share/Trash/info"
  fi
fi

# ------------------------------------------------------------------
# 6. System Logs, Coredumps & KDE Baloo
# ------------------------------------------------------------------
echo
echo "=== 6. System Coredumps, Journald & KDE Baloo ==="
if [[ -d /var/lib/systemd/coredump ]]; then
  echo "Systemd coredumps: $(human_size /var/lib/systemd/coredump)"
  if confirm "Delete systemd coredumps in /var/lib/systemd/coredump (requires sudo)?" safe; then
    run_cmd sudo find /var/lib/systemd/coredump -mindepth 1 -maxdepth 1 -delete
  fi
fi

if command -v journalctl >/dev/null 2>&1; then
  journalctl --disk-usage || true
  if confirm "Vacuum systemd journal logs down to 500M (requires sudo)?" safe; then
    run_cmd sudo journalctl --vacuum-size=500M
  fi
fi

if [[ -d "$HOME/.local/share/baloo" ]]; then
  echo "KDE Baloo search index: ~/.local/share/baloo ($(human_size "$HOME/.local/share/baloo"))"
  if confirm "Purge KDE Baloo file search index (it will rebuild cleanly if enabled)?" optional; then
    if command -v balooctl6 >/dev/null 2>&1; then
      run_cmd balooctl6 purge
    else
      rm_paths "$HOME/.local/share/baloo"
    fi
  fi
fi

# ------------------------------------------------------------------
# 7. Optional / Check-Before-Deleting Items (skipped in --safe)
# ------------------------------------------------------------------
echo
echo "=== 7. Optional Stale Artifacts & Toolchains ==="

shopt -s nullglob
VALIDATION_DIRS=(
  "$HOME/pz-validation"
  "$HOME"/project-zomboid-validation.*
  "$HOME/source/reapers-recovery-validation-vJCp2o"
)
shopt -u nullglob
if [[ ${#VALIDATION_DIRS[@]} -gt 0 ]]; then
  du -sh -- "${VALIDATION_DIRS[@]}" 2>/dev/null || true
  if confirm "Remove old Project Zomboid & Reapers validation directories?" optional; then
    rm_paths "${VALIDATION_DIRS[@]}"
  fi
fi

if [[ -f "$HOME/.local/bin/sui-debug" ]]; then
  echo "sui-debug binary: ~/.local/bin/sui-debug ($(human_size "$HOME/.local/bin/sui-debug"))"
  if confirm "Remove ~/.local/bin/sui-debug?" optional; then
    rm_paths "$HOME/.local/bin/sui-debug"
  fi
fi

if [[ -d "$HOME/.platformio" ]]; then
  echo "PlatformIO: ~/.platformio ($(human_size "$HOME/.platformio"))"
  if confirm "Remove ~/.platformio (packages/tools; re-downloaded on next PlatformIO build)?" optional; then
    rm_paths "$HOME/.platformio"
  fi
fi

if [[ -d "$HOME/.rustup/toolchains" ]]; then
  echo "Rustup toolchains: ~/.rustup/toolchains ($(human_size "$HOME/.rustup/toolchains"))"
  if confirm "Remove ~/.rustup/toolchains (Nix already provides rust-1_99)?" optional; then
    rm_paths "$HOME/.rustup/toolchains"
  fi
fi

if [[ -d "$HOME/source/nixpkgs" ]]; then
  echo "Local nixpkgs checkout: ~/source/nixpkgs ($(human_size "$HOME/source/nixpkgs"))"
  if confirm "Remove ~/source/nixpkgs?" optional; then
    rm_paths "$HOME/source/nixpkgs"
  fi
fi

echo
echo "================================================================"
echo " Disk usage after cleanup:"
df -h /
AFTER_KB="$(df_used_kb)"
if [[ "$DRY_RUN" == true ]]; then
  echo " Dry run complete; no changes were made."
else
  FREED_KB=$(( BEFORE_KB - AFTER_KB ))
  awk -v kb="$FREED_KB" 'BEGIN { printf " Reclaimed: %.2f GiB\n", kb / 1048576 }'
fi
echo "================================================================"
