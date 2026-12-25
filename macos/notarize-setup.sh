#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

PROFILE="${NOTARY_PROFILE:-LambDaNotary}"

echo "=== LambDa Mac Notarization Readiness Check ==="
echo ""

DEV_ID="$(security find-identity -v -p codesigning | grep -F 'Developer ID Application:' | head -n 1 | sed -E 's/.*"([^"]+)".*/\1/' || true)"

if [ -z "$DEV_ID" ]; then
    echo "Status: No 'Developer ID Application' certificate found in Keychain."
    echo ""
    echo "Currently installed signing identities:"
    security find-identity -v -p codesigning
    echo ""
    echo "To share LambDa with zero macOS Gatekeeper warnings (2-minute one-time setup):"
    echo "  1. Open Xcode -> Settings (Cmd+,) -> Accounts -> Select your Apple Developer Team (6Q92BDDXU3)"
    echo "     -> Click 'Manage Certificates...' -> Click '+' -> Choose 'Developer ID Application'."
    echo "  2. Create an App-Specific Password at https://account.apple.com -> Sign-In and Security -> App-Specific Passwords."
    echo "  3. Store your notarization credentials in Keychain once:"
    echo "       xcrun notarytool store-credentials \"$PROFILE\" \\"
    echo "         --apple-id \"YOUR_APPLE_ID_EMAIL\" \\"
    echo "         --team-id \"6Q92BDDXU3\" \\"
    echo "         --password \"xxxx-xxxx-xxxx-xxxx\""
    echo "  4. Re-run this script: ./notarize-setup.sh"
    exit 0
fi

echo "Found Developer ID certificate:"
echo "  $DEV_ID"
echo ""

if ! xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
    echo "Status: Keychain notary profile '$PROFILE' is not configured yet."
    echo ""
    echo "Run this one-time command to store your Apple Notary credentials:"
    echo "  xcrun notarytool store-credentials \"$PROFILE\" \\"
    echo "    --apple-id \"YOUR_APPLE_ID_EMAIL\" \\"
    echo "    --team-id \"6Q92BDDXU3\" \\"
    echo "    --password \"xxxx-xxxx-xxxx-xxxx\""
    echo ""
    echo "Then re-run: ./notarize-setup.sh"
    exit 0
fi

echo "Found notary profile '$PROFILE'. Building, signing, notarizing, and stapling LambDa..."
SIGN_IDENTITY="$DEV_ID" NOTARY_PROFILE="$PROFILE" ./package-dmg.sh

DMG_LATEST="$(ls -t ../Dist/LambDa-*.dmg | head -n 1)"
echo ""
echo "=== Verifying Gatekeeper Assessment ==="
spctl --assess --type open --context context:primary-signature -vv "$DMG_LATEST"
xcrun stapler validate "$DMG_LATEST"
echo ""
echo "SUCCESS: $DMG_LATEST is signed, notarized, and stapled for zero-warning sharing!"
