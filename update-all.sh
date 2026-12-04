#!/usr/bin/env bash

if [ -z "$CHOCO_PACKAGES_DIR" ]; then
    echo "Please add CHOCO_PACKAGES_DIR environment variable"
    exit 1
fi

# Packages with support for auto update
packages=("adguard" "mistral-vibe")
failed=()

# Update all packages
echo "Checking supported auto update Packages"
for pkg in "${packages[@]}"; do
    echo "=== $pkg ==="
    if (cd "$CHOCO_PACKAGES_DIR/$pkg" && bash update.sh); then
        echo "$pkg: OK"
    else
        echo "$pkg: FAILED"
        failed+=("$pkg")
    fi
done

if [ ${#failed[@]} -gt 0 ]; then
    echo "Failed packages: ${failed[*]}"
    exit 1
else
    echo "All packages scanned"
fi