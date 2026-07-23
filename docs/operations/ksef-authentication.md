# Authenticating KSeFolio to KSeF 2.0

**Reviewed against official documentation:** 2026-07-23

This document separates two independent trust boundaries:

1. **KSeFolio app sign-in** uses OIDC or a one-time `ksefen_…` enrollment
   token to create a device-bound KSeFolio session.
2. **KSeF authorization** is performed by the server worker against the
   Ministry of Finance API. The Apple apps never import or hold a KSeF private
   key.

An enrollment token shown by `ksefolio-server bootstrap` or `enroll` is
therefore **not** a KSeF token and cannot authorize invoice access.

## Official KSeF requirements

This repository is pinned to KSeF API **2.6.1**. The newest official repository
release is **2.7.0**, published 21 July 2026, but its published rollout schedule
places it on TEST first while 2.6.1 remains the deployed DEMO/PRD baseline.
Version 2.7.0 adds collective identifiers and a TEST-only certificate-expiry
fixture; it does not change the authentication flow implemented here. Always
verify the
[MF API changelog](https://github.com/CIRFMF/ksef-api/blob/main/api-changelog.md)
and [official releases](https://github.com/CIRFMF/ksef-api/releases) for the
specific environment before deploying.

The KSeF 2.0 flow is challenge → signed XAdES `AuthTokenRequest` → status
polling → one-time JWT redemption. KSeFolio implements that XAdES path. It does
not currently implement the alternative KSeF-token login endpoint.

Status `100` means that authentication is still in progress. On DEMO and PRD,
qualified-certificate OCSP/CRL verification can legitimately keep the
operation in that state. KSeFolio polls once per second for up to five minutes
before returning the job to the worker retry path; it does not treat the first
delayed response as a certificate failure. The official 2.6.1 status endpoint
keeps an authentication operation available for seven days.

Use a KSeF certificate whose purpose/type is **Authentication**. An `Offline`
certificate is only for offline invoice verification and cannot authenticate.
The certificate identifies the signer; it does not carry permissions. The
signer must already have an active permission in the selected company NIP
context.

Official sources:

- [MF authentication flow](https://github.com/CIRFMF/ksef-api/blob/main/uwierzytelnianie.md)
- [MF KSeF certificate model and API](https://github.com/CIRFMF/ksef-api/blob/main/certyfikaty-KSeF.md)
- [MF API changelog](https://github.com/CIRFMF/ksef-api/blob/main/api-changelog.md)
- [KSeF certificate overview](https://ksef.podatki.gov.pl/informacje-ogolne-ksef-20/certyfikaty-ksef/)
- [MF taxpayer-app manual](https://ksef.podatki.gov.pl/media/20shej34/aplikacja-podatnika-ksef-20-podrecznik-uzytkownika_01042026.pdf)
- [Environment-separation warning](https://www.gov.pl/web/finanse/przypominamy-o-zasadach-poprawnego-korzystania-ze-srodowiska-produkcyjnego-systemu-ksef-20-w-zakresie-kluczy-kryptograficznych-oraz-certyfikatow-i-tokenow-ksef)

TEST, DEMO, and PRD are separate systems. Create the certificate, permissions,
and encryption keys in the environment you will actually use.

KSeF tokens and certificates are not functionally equivalent. MF states that
both are available from 1 February 2026, with certificates intended to remain
after tokens are withdrawn from 1 January 2027. KSeFolio’s current worker uses
an Authentication certificate and XAdES; generating a KSeF token does not make
this version compatible with token login.

## Obtain an Authentication certificate

In the official Aplikacja Podatnika KSeF 2.0:

1. Sign in for the intended company context. A JDG can normally use Profil
   Zaufany or a qualified signature. A company without a qualified seal may
   first need ZAW-FA.
2. Confirm that the person/certificate identity has permission to access
   invoices for the company NIP.
3. Open **Certyfikaty** and request a certificate with purpose
   **Uwierzytelnienie w systemie KSeF**.
4. Keep the downloaded password-protected `.key` file and its password. The
   private key cannot be recovered from KSeF later.
5. Download the active certificate as PEM (`.crt`).

Do not choose **Podpis linku weryfikacyjnego wystawcy** / `Offline`; KSeFolio
will reject a certificate that lacks the Digital Signature key usage.

The KSeF certificate itself grants no invoice permissions and is not bound to
one company context. KSeF checks the authenticated identity’s current
permissions for the selected NIP. If authentication succeeds but invoice
access is denied, correct the KSeF permission assignment rather than issuing a
new certificate blindly.

## Provision a TEST or controlled self-hosted worker

The current runnable provider accepts a matching **RSA 2048** certificate and
private key. MF also permits EC P-256 and recommends EC for new API-generated
certificates, but EC signing is not implemented in KSeFolio yet. Choose RSA
when requesting a certificate that must work with this version.

The official taxpayer app protects its `.key` file. First confirm that OpenSSL
can read the exported key with its password:

```bash
openssl pkey \
  -in "/absolute/path/from-taxpayer-app/company-auth.key" \
  -passin file:"/absolute/path/to/taxpayer-app-key-password" \
  -check -noout
```

If that check fails, stop: this version cannot import that key encoding
directly. If it succeeds, decrypt the key directly into the provisioning
command through a pipe so an unencrypted temporary key is not written to disk:

```bash
install -d -m 700 "$HOME/.config/ksefolio/credentials"
printf '%s\n' 'replace-with-a-new-long-sealing-passphrase' \
  > "$HOME/.config/ksefolio/credentials/sealed-key.passphrase"
chmod 600 \
  "$HOME/.config/ksefolio/credentials/sealed-key.passphrase" \
  "/absolute/path/from-taxpayer-app/company-auth.key" \
  "/absolute/path/to/taxpayer-app-key-password"

export KSEFOLIO_DATABASE_URL='postgres://ksefolio:development-only-password@127.0.0.1:5432/ksefolio'

openssl pkey \
  -in "/absolute/path/from-taxpayer-app/company-auth.key" \
  -passin file:"/absolute/path/to/taxpayer-app-key-password" \
  -outform DER |
  cargo run --manifest-path server/Cargo.toml -p ksefolio-server -- \
    provision-ksef-credential \
    --organization-id 'UUID_PRINTED_BY_BOOTSTRAP' \
    --certificate "/absolute/path/from-taxpayer-app/company-auth.crt" \
    --private-key - \
    --output "$HOME/.config/ksefolio/credentials/company-auth.sealed" \
    --sealed-key-passphrase-file \
      "$HOME/.config/ksefolio/credentials/sealed-key.passphrase"
```

The command fails closed when:

- the certificate is not valid DER/PEM;
- it is not RSA 2048;
- its KeyUsage does not allow authentication signatures;
- the private key does not match the certificate;
- a source secret file is not mode `0600`;
- the output already exists; or
- the organization/credential metadata cannot be registered.

It derives the serial number, SHA-256 fingerprint, subject, and validity
directly from the certificate. It never prints private-key material.

## Start the worker

For a TEST run against the database and MinIO published by Community Compose:

```bash
export KSEFOLIO_DATABASE_URL='postgres://ksefolio:development-only-password@127.0.0.1:5432/ksefolio'
export KSEFOLIO_S3_ENDPOINT='http://127.0.0.1:9000'
export KSEFOLIO_S3_BUCKET='ksefolio'
export KSEFOLIO_S3_ACCESS_KEY='ksefolio-development'
export KSEFOLIO_S3_SECRET_KEY='ksefolio-development-secret'
export KSEFOLIO_S3_REGION='us-east-1'
export KSEFOLIO_S3_PATH_STYLE='true'

export KSEFOLIO_KSEF_ENV='test'
export KSEFOLIO_KSEF_TEST_NIP='SYNTHETIC_TEST_NIP'
export KSEFOLIO_ALLOW_SOFTWARE_KEYS='true'
export KSEFOLIO_LOCAL_SIGNING_KEY_PATH="$HOME/.config/ksefolio/credentials/company-auth.sealed"
export KSEFOLIO_LOCAL_SIGNING_KEY_PASSPHRASE_FILE="$HOME/.config/ksefolio/credentials/sealed-key.passphrase"
export KSEFOLIO_LOCAL_KEY_REF='local-encrypted'

cargo run --manifest-path server/Cargo.toml -p ksefolio-server -- \
  worker --worker-id ksef-test-1 --max-jobs 25 --poll-secs 5
```

`KSEFOLIO_KSEF_TEST_NIP` is honored only in TEST. DEMO and PRD always use the
organization NIP stored by `bootstrap`.

Then enroll/sign in to the Apple app separately, open **Settings → KSeF
Connections**, and verify that the server-provisioned certificate metadata is
visible. Enqueue a sync run and inspect **Operations** plus worker logs.

## Current production boundary

The local sealed-key provider is an explicit software-key escape hatch. It is
appropriate for TEST and controlled self-hosted evaluation, but it is **not
the approved production custody design**. Production still requires the
planned non-exportable PKCS#11/HSM (or equivalently reviewed KMS) provider,
rotation/revocation evidence, and a live MF conformance run. The persistence
model recognizes `pkcs11` and `cloud_kms` metadata, but the live worker rejects
those provider kinds today; do not register them and assume they work.

Consequently:

- app/backend sign-in is locally runnable;
- server-side KSeF XAdES authentication is implemented and offline-tested;
- real KSeF TEST/DEMO/PRD acceptance is not yet proven in this repository;
- production KSeF authentication is **not ready** until the custody provider
  and live evidence gates are complete.

For confidential deployment questions, contact RSI Tech at
`info@rsitech.ai`. Never send a KSeF private key, its password, a token, or
unredacted taxpayer/invoice data by email or in a GitHub issue.
