#!/bin/zsh
# Signs ClickShift with the same self-signed certificate every time, so macOS sees each build as the
# same app and keeps its Accessibility permission. It doesn't replace Apple notarization.
#
#   ./signing.sh create           once per project: make the certificate, back it up, record its fingerprint
#   ./signing.sh check            succeed only if this Mac can sign with the recorded certificate
#   ./signing.sh sign <app>       sign with it, or ad-hoc if this Mac doesn't have it
set -euo pipefail
cd "$(dirname "$0")"

NAME="ClickShift Signing"
BUNDLE_ID="io.github.andriitrebukhin.clickshift"
FINGERPRINT_FILE="signing-cert.sha1" # public: identifies the certificate, can't sign anything
KEYCHAIN="${CLICKSHIFT_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"

die() { echo "error: $*" >&2; exit 1; }

# True if the private key for the recorded certificate is in a keychain on this Mac.
have_certificate() {
    [[ -f "$FINGERPRINT_FILE" ]] || return 1
    HASH="$(<"$FINGERPRINT_FILE")"
    [[ "$HASH" =~ '^[0-9A-F]{40}$' ]] || die "$FINGERPRINT_FILE is not a SHA-1 fingerprint"
    # No -v: a self-signed certificate is listed as untrusted, which is fine for signing.
    [[ "$(security find-identity -p codesigning)" == *"$HASH"* ]]
}

create() {
    [[ ! -e "$FINGERPRINT_FILE" ]] || die "$FINGERPRINT_FILE already exists. A new certificate would make every user grant Accessibility again.
On a new Mac, import your backup instead (see README)."
    local backup="${1:-$HOME/ClickShift-signing.p12}"
    [[ ! -e "$backup" ]] || die "$backup already exists"

    local pass again
    read -rs "pass?Choose a password for the certificate backup: "; echo
    [[ ${#pass} -ge 8 ]] || die "use at least 8 characters"
    read -rs "again?Repeat it: "; echo
    [[ "$pass" == "$again" ]] || die "passwords don't match"

    umask 077
    TMP="$(mktemp -d)"
    trap 'rm -rf "$TMP"' EXIT
    cat > "$TMP/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
    /usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 7300 -config "$TMP/cert.cnf" \
        -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null || die "could not create the certificate"
    local hash
    hash="$(/usr/bin/openssl x509 -in "$TMP/cert.pem" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d :)"

    # Backup first, so the key never exists only in the keychain.
    P12_PASS="$pass" /usr/bin/openssl pkcs12 -export -name "$NAME" -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
        -out "$backup" -passout env:P12_PASS
    # `security` takes the password as an argument, so give it a throwaway one instead of yours.
    local once; once="$(uuidgen)"
    P12_PASS="$once" /usr/bin/openssl pkcs12 -export -name "$NAME" -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
        -out "$TMP/import.p12" -passout env:P12_PASS
    security import "$TMP/import.p12" -k "$KEYCHAIN" -P "$once" -T /usr/bin/codesign >/dev/null \
        || { rm -f "$backup"; die "could not add the certificate to $KEYCHAIN"; }

    echo "$hash" > "$FINGERPRINT_FILE"
    chmod 644 "$FINGERPRINT_FILE"
    echo
    echo "Certificate added to your keychain. Next:"
    echo "  1. Move $backup somewhere safe and private, with its password. Never commit it."
    echo "  2. Commit $FINGERPRINT_FILE."
}

sign() {
    local app="$1"
    [[ -d "$app" ]] || die "$app not found"
    if have_certificate; then
        codesign --force --sign "$HASH" --identifier "$BUNDLE_ID" "$app"
        codesign --verify --strict "$app"
        echo "Signed with the ClickShift certificate: same identity as every other build signed with it"
    else
        codesign --force --sign - --identifier "$BUNDLE_ID" "$app"
        echo "Signed ad-hoc (no ClickShift certificate on this Mac): re-add Accessibility after each build"
    fi
}

case "${1:-}" in
    create) create "${2:-}" ;;
    check) have_certificate || die "the ClickShift signing certificate isn't on this Mac (run ./signing.sh create, or import your backup)" ;;
    sign) [[ $# -eq 2 ]] || die "usage: ./signing.sh sign <app>"; sign "$2" ;;
    *) sed -n '2,8p' "$0"; exit 1 ;;
esac
