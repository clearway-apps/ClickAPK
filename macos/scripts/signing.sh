# Sourced by build_app.sh. An isolated build needs no certificate or private key.
SIGNING_MODE="${CLICKAPK_SIGNING_MODE:-${CLICKANDROID_SIGNING_MODE:-adhoc}}"

configure_signing() {
    local policy=() name identities
    case "$SIGNING_MODE" in
        adhoc)
            SIGNING_IDENTITY="-"
            SIGNING_FLAGS=(--timestamp=none)
            echo "==> Signing mode: ad hoc (no certificate or notarization)"
            return 0
            ;;
        self-signed)
            name="Clearway Dev"
            SIGNING_FLAGS=(--timestamp=none)
            # -v would omit self-signed identities without a trusted chain.
            policy=(-p codesigning)
            SIGNING_IDENTITY="${CLICKAPK_SELF_SIGNED_IDENTITY:-${CLICKANDROID_SELF_SIGNED_IDENTITY:-}}"
            ;;
        developer-id|app-store)
            SIGNING_IDENTITY="${CLICKAPK_APPLE_IDENTITY:-${CLICKANDROID_APPLE_IDENTITY:-}}"
            policy=(-v -p codesigning)
            if [[ "$SIGNING_MODE" == developer-id ]]; then
                name="Developer ID Application:"
                SIGNING_FLAGS=(--options runtime --timestamp)
            else
                name="Apple Distribution:"
                SIGNING_FLAGS=(--timestamp)
            fi
            ;;
        *)
            echo "Use adhoc, self-signed, developer-id or app-store for CLICKAPK_SIGNING_MODE." >&2
            return 1
            ;;
    esac

    identities="$(/usr/bin/security find-identity "${policy[@]}")"
    if [[ "$SIGNING_MODE" == self-signed && -z "$SIGNING_IDENTITY" ]]; then
        SIGNING_IDENTITY="$(awk '/"Clearway Dev"/ {print $2}' <<< "$identities" | sort -u)"
    fi
    SIGNING_IDENTITY="$(printf '%s' "$SIGNING_IDENTITY" | tr 'a-f' 'A-F')"
    if [[ ! "$SIGNING_IDENTITY" =~ ^[0-9A-F]{40}$ ]] ||
        ! grep -Fq "$SIGNING_IDENTITY \"$name" <<< "$identities"; then
        echo "Expected one $name identity. Check the keychain and signing fingerprint." >&2
        return 1
    fi
    SIGNING_REQUIREMENT="certificate leaf = H\"$SIGNING_IDENTITY\""
    if [[ "$SIGNING_MODE" != self-signed ]]; then
        SIGNING_REQUIREMENT="anchor apple generic and $SIGNING_REQUIREMENT"
    fi
    echo "==> Signing mode: $SIGNING_MODE ($name)"
}

sign_component() {
    local target="$1"
    shift
    /usr/bin/codesign --force --sign "$SIGNING_IDENTITY" "${SIGNING_FLAGS[@]}" "$@" "$target"
    if [[ "$SIGNING_MODE" == adhoc ]]; then
        /usr/bin/codesign --verify --strict --all-architectures "$target"
    else
        /usr/bin/codesign --verify --strict --all-architectures -R="$SIGNING_REQUIREMENT" "$target"
    fi
}
