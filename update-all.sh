#!/usr/bin/env bash

if [ -z "$CHOCO_PACKAGES_DIR" ]; then
    echo "Please add CHOCO_PACKAGES_DIR environment variable"
    exit 1
fi

# Packages with support for auto update
packages=("adguard" "mistral-vibe")

# Update all packages
echo "Checking supported auto update Packages"
for pkg in "${packages[@]}"; do
    echo "=== $pkg ==="
    (
        cd "$CHOCO_PACKAGES_DIR/$pkg" || exit 1
        bash update.sh
    )
done

echo "All packages checked"