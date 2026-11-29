#!/usr/bin/env bash
#
# Makes the certificate every Mac build of Notchy is signed with. Once, ever.
#
#   scripts/create-signing-identity.sh                  make it, in this Mac's login keychain
#   scripts/create-signing-identity.sh --check          sign a throwaway file with it, and say so
#   scripts/create-signing-identity.sh --github-secret  give it to the release workflow
#
# Why it exists, and why it is self-signed: scripts/signing.sh.
#
# A second certificate is refused, and that is the point of this script more
# than making the first one. A new certificate is a new designated
# requirement: every installed copy would lose its permissions at the next
# update, which is exactly what this is here to stop. Losing the private key
# does the same, so keep the backup this asks for at the end.
#
# On a new Mac, do not run this: import the backup instead, then --check.
#   security import notchy-signing.p12 -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=scripts/signing.sh
source scripts/signing.sh

NAME="Notchy Code Signing"
DAYS=7305 # twenty years
# The repository whose release workflow signs (.github/workflows/macos-release.yml).
REPO="${NOTCHY_REPO:-cauarat/windows-atoll-}"
# The system's own openssl (LibreSSL), not whichever one is first on PATH:
# its PKCS#12 is the one security(1) was tried with.
OPENSSL=/usr/bin/openssl

say() { printf '\n  %s\n' "$*"; }
die() { printf '\n  error: %s\n\n' "$*" >&2; exit 1; }

TMP=""
cleanup() { [ -n "$TMP" ] && rm -rf "$TMP"; return 0; }
trap cleanup EXIT
scratch() { umask 077; TMP=$(mktemp -d "${TMPDIR:-/tmp}/notchy-signing.XXXXXX"); }

# Signs a copy of /usr/bin/true the way every build is signed, and reads the
# requirement back. The first time, macOS asks whether codesign may use the
# key — once, here, rather than in the middle of somebody's build.
check() {
  local sha
  sha=$(notchy_identity) || die "no keychain here has the certificate scripts/notchy-signing.sha1 pins ($(notchy_pinned_sha1 || echo "nothing is pinned"))"
  [ -n "$TMP" ] || scratch
  cp /usr/bin/true "$TMP/notchy-signing-check"
  say "Signing a throwaway file with $NAME ($sha)…"
  say "If macOS asks whether codesign may use the key (it shows as \"Imported Private Key\"), enter your login password and choose Always Allow. Allow alone would ask again on every build."
  notchy_sign "$TMP/notchy-signing-check" 2>&1 | sed 's/^/    /' \
    || die "codesign could not sign with it — run --check again to retry"
  say "Signed, and pinned: $(notchy_signature_of "$TMP/notchy-signing-check")"
}

create() {
  local pinned existing login sha pass
  if pinned=$(notchy_pinned_sha1); then
    notchy_identity >/dev/null && die "this Mac already has the Notchy certificate ($pinned). Nothing to do: --check signs with it, --github-secret hands it to the release workflow."
    die "scripts/notchy-signing.sha1 pins $pinned, and no keychain here has it.
  Import the backup rather than make a new one — a new certificate would cost every
  user every permission they gave Notchy, at the next update:
    security import notchy-signing.p12 -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign
    scripts/create-signing-identity.sh --check
  Only if the key is gone for good: delete scripts/notchy-signing.sha1 and run this again."
  fi

  # A "Notchy Code Signing" that nothing pins is a run that stopped halfway,
  # or someone else's. Either way a second one with the same name is the
  # wrong answer: say which it is and stop.
  existing=$(security find-certificate -a -Z -c "$NAME" ${NOTCHY_SIGNING_KEYCHAIN:+"$NOTCHY_SIGNING_KEYCHAIN"} 2>/dev/null \
    | sed -n 's/^SHA-1 hash: //p' | paste -sd, - || true)
  [ -z "$existing" ] || die "a \"$NAME\" certificate is already in a keychain (SHA-1 $existing) but nothing pins it. If it is the one, write its SHA-1 to scripts/notchy-signing.sha1 and run --check; if not, delete it in Keychain Access first."

  # NOTCHY_SIGNING_KEYCHAIN is scripts/test-signing.sh's throwaway keychain;
  # everyone else gets the login keychain.
  login=${NOTCHY_SIGNING_KEYCHAIN:-$(security login-keychain 2>/dev/null | sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//' || true)}
  [ -n "$login" ] || login="$HOME/Library/Keychains/login.keychain-db"
  [ -f "$login" ] || die "no keychain at $login"

  scratch

  # The subject is the common name and nothing else. With an organization in
  # it, codesign pins the requirement to the root (`certificate root = H"…"`)
  # instead of the leaf — the same certificate here, but every check in
  # scripts/ looks for `certificate leaf`. A code-signing certificate that is
  # not a CA, for twenty years: macOS has nothing to renew, and a renewal
  # would be a new requirement anyway.
  cat >"$TMP/cert.cnf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions    = ext
prompt             = no
[ dn ]
CN = $NAME
[ ext ]
basicConstraints     = critical, CA:false
keyUsage             = critical, digitalSignature
extendedKeyUsage     = critical, codeSigning
subjectKeyIdentifier = hash
EOF

  say "Making $NAME (RSA 3072, self-signed, twenty years)…"
  "$OPENSSL" req -new -x509 -newkey rsa:3072 -nodes -sha256 -days "$DAYS" \
    -config "$TMP/cert.cnf" -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null \
    || die "openssl could not make the certificate"
  sha=$("$OPENSSL" x509 -in "$TMP/cert.pem" -noout -fingerprint -sha1 | sed -e 's/.*=//' -e 's/://g' | tr '[:lower:]' '[:upper:]')
  [[ "$sha" =~ ^[0-9A-F]{40}$ ]] || die "could not read the new certificate's SHA-1"

  # Into the login keychain through a PKCS#12 that lives a few seconds, under
  # a password nobody will ever need, and only codesign may use the key
  # without asking.
  pass=$("$OPENSSL" rand -hex 32)
  P12_PASSWORD="$pass" "$OPENSSL" pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -name "$NAME" -out "$TMP/identity.p12" -passout env:P12_PASSWORD \
    || die "openssl could not package the certificate"
  rm -f "$TMP/key.pem"
  security import "$TMP/identity.p12" -k "$login" -P "$pass" -f pkcs12 -T /usr/bin/codesign >/dev/null \
    || die "security could not import it into $login"
  rm -f "$TMP/identity.p12" "$TMP/cert.pem"

  # In the login keychain, check below makes macOS ask whether codesign may use
  # the key, and Always Allow is the answer. scripts/test-signing.sh's
  # throwaway keychain has nobody to answer on a runner, so the test hands
  # over that keychain's password, and codesign is let in here the way the
  # release workflow lets it into its own. Never the login keychain this way:
  # set-key-partition-list rewrites every signing key in the keychain it is
  # given, and the Always Allow dialog changes this key alone.
  if [ -n "${NOTCHY_SIGNING_KEYCHAIN:-}" ] && [ -n "${NOTCHY_SIGNING_KEYCHAIN_PASSWORD:-}" ]; then
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s \
      -k "$NOTCHY_SIGNING_KEYCHAIN_PASSWORD" "$login" >/dev/null \
      || die "security could not let codesign use the key in $login"
  fi

  # In lower case, as `codesign -d -r-` prints it, so that anyone holding the
  # two side by side sees the same string.
  tr '[:upper:]' '[:lower:]' <<<"$sha" >"$NOTCHY_SIGNING_SHA1_FILE"
  [ "$(notchy_identity || true)" = "$sha" ] \
    || die "imported, but find-identity does not see $sha in any keychain on the search list"
  say "In $login, and pinned in scripts/notchy-signing.sha1: $sha"

  check

  cat <<EOF

  Next:
    1. Commit scripts/notchy-signing.sha1. Every build reads it to pick the certificate.
    2. scripts/create-signing-identity.sh --github-secret
       so the release workflow signs with the same one.
    3. Back it up. In Keychain Access, under login → My Certificates, select
       "$NAME" and File → Export Items… as a .p12 with a strong password.
       Put the file and the password in your password manager, then delete the
       file. Without it, a lost Mac means a new certificate, and every user
       giving Notchy its permissions again.

EOF
}

# The identity, as a PKCS#12 under a password made for it, straight into two
# repository secrets: it is never written to disk. Exported by a few lines of
# Swift rather than `security export -t identities`, which takes every
# identity in the keychain — an Apple Development key included, on a Mac that
# has one — and would upload them all.
github_secret() {
  local sha pass p12 got
  sha=$(notchy_identity) || die "no keychain here has the certificate scripts/notchy-signing.sha1 pins ($(notchy_pinned_sha1 || echo "nothing is pinned")). Make it first."
  command -v gh >/dev/null || die "gh is not installed (brew install gh)"
  gh auth status >/dev/null 2>&1 || die "gh is not signed in (gh auth login)"

  scratch
  cat >"$TMP/export.swift" <<'SWIFT'
import CryptoKit
import Foundation
import Security

// notchy-export-identity <sha1>: the identity whose certificate has that
// SHA-1, as PKCS#12 on stdout, wrapped with $P12_PASSWORD. Nothing else.
let want = CommandLine.arguments[1].lowercased()
guard let password = ProcessInfo.processInfo.environment["P12_PASSWORD"], !password.isEmpty else { exit(64) }
let query: [String: Any] = [
  kSecClass as String: kSecClassIdentity,
  kSecMatchLimit as String: kSecMatchLimitAll,
  kSecReturnRef as String: true,
]
var found: CFTypeRef?
guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
      let identities = found as? [SecIdentity] else { exit(1) }
// Kept alive across the call: the parameters hold it unretained.
let passphrase = password as NSString
for identity in identities {
  var certificate: SecCertificate?
  guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate else { continue }
  let der = SecCertificateCopyData(certificate) as Data
  guard Insecure.SHA1.hash(data: der).map({ String(format: "%02x", $0) }).joined() == want else { continue }
  var data: CFData?
  let status: OSStatus = withExtendedLifetime(passphrase) {
    var params = SecItemImportExportKeyParameters(
      version: UInt32(SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION), flags: [],
      passphrase: Unmanaged.passUnretained(passphrase as CFTypeRef),
      alertTitle: nil, alertPrompt: nil, accessRef: nil, keyUsage: nil, keyAttributes: nil)
    return SecItemExport(identity, .formatPKCS12, [], &params, &data)
  }
  guard status == errSecSuccess, let data else {
    FileHandle.standardError.write(Data("export refused (\(status))\n".utf8))
    exit(2)
  }
  FileHandle.standardOutput.write(data as Data)
  exit(0)
}
exit(1)
SWIFT
  # Compiled rather than run with `swift`, so the Keychain dialog names it.
  xcrun swiftc -O -o "$TMP/notchy-export-identity" "$TMP/export.swift" 2>/dev/null \
    || die "could not compile the exporter (needs Xcode's swiftc)"

  pass=$("$OPENSSL" rand -hex 32)
  say "macOS now asks whether notchy-export-identity may export the key (it shows as \"Imported Private Key\"): enter your login password and choose Allow — not Always Allow."
  p12=$(P12_PASSWORD="$pass" "$TMP/notchy-export-identity" "$sha" | base64 | tr -d '\n') \
    || die "the export was refused or failed; the secrets were left as they were"

  # Read back before it replaces whatever the secret holds now.
  got=$(printf '%s' "$p12" | base64 --decode \
    | P12_PASSWORD="$pass" "$OPENSSL" pkcs12 -nokeys -passin env:P12_PASSWORD 2>/dev/null \
    | "$OPENSSL" x509 -noout -fingerprint -sha1 2>/dev/null | sed -e 's/.*=//' -e 's/://g' | tr '[:lower:]' '[:upper:]') || true
  [ "$got" = "$sha" ] || die "the export does not hold $sha; the secrets were left as they were"

  say "Setting NOTCHY_SIGNING_P12 and NOTCHY_SIGNING_P12_PASSWORD on $REPO…"
  printf '%s' "$p12" | gh secret set NOTCHY_SIGNING_P12 --repo "$REPO" \
    || die "gh could not set NOTCHY_SIGNING_P12; nothing changed"
  printf '%s' "$pass" | gh secret set NOTCHY_SIGNING_P12_PASSWORD --repo "$REPO" \
    || die "NOTCHY_SIGNING_P12 is set but its password is not, so the two no longer match: run --github-secret again"
  cat <<EOF

  The release workflow now signs with $NAME ($sha).

  The secret is not a backup: nobody can read it back out of GitHub. If the
  .p12 is not in your password manager yet, export it now — Keychain Access,
  login → My Certificates, "$NAME", File → Export Items… — and keep the file
  and its password there.

EOF
}

case "${1:-}" in
  "")              create ;;
  --check)         check ;;
  --github-secret) github_secret ;;
  -h|--help)       awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0" ;;
  *)               die "unknown option '$1' (see --help)" ;;
esac
