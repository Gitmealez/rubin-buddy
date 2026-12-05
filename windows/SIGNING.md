# Signing Rick for Windows

Windows 11's **Smart App Control** (on by default on many new PCs) and
signed-only app policies refuse to run anything unsigned. `install.ps1`
builds `rick.exe` on the user's PC, which avoids SmartScreen but produces an
unsigned program, so on those PCs Rick installs but can't start.

The fix is a signed `rick.exe` for each version. Everything for it is already
in the repo and switched off:

- `.github/workflows/windows-signed.yml` builds `rick.exe` with the same
  compiler line as `install.ps1`, signs it with **Azure Artifact Signing**
  (formerly Trusted Signing), checks the signature, and attaches `rick.exe` and
  `rick.exe.sha256` to that version's GitHub release. `release.yml` runs it after
  every release. Until the repository variables below exist, it is skipped.
- `install.ps1` downloads that `rick.exe` and uses it only when its SHA-256
  matches, `Get-AuthenticodeSignature` says **Valid**, and the signer is exactly
  the subject in `windows/signing.json`. Anything else (no release asset yet,
  a mismatch, someone else's signature) and it builds from source, as before.
  Beta installs always build from source.
- `windows/tests/check-signed-build.ps1` covers all of that; CI runs it with a
  throwaway trusted certificate to prove the happy path too.

Microsoft lists Smart App Control among the scenarios Artifact Signing's
Public Trust certificates are designed for. Its certificates chain to the
Microsoft Identity Verification Root Certificate Authority 2020.

## What you need to do (once)

Only the owner can do these: they involve a paid Azure account and an identity
check.

**Who can sign up.** Individual developers must be in the United States or
Canada. Organizations: US, Canada, EU, UK, Australia, New Zealand, Japan,
South Korea, Singapore, Switzerland, Norway, Israel. Check current pricing for
the Basic SKU on Azure's pricing page before you start.

1. **Azure account and subscription.** For an individual identity, the billing
   account type must be *Individual*, with the same name and address as your
   government ID.
2. **Create an Artifact Signing account** (Basic SKU) in the Azure portal.
   Note its region's endpoint, for example `https://eus.codesigning.azure.net/`
   for East US or `https://weu.codesigning.azure.net/` for West Europe.
3. **Identity validation.** Give yourself the role *Artifact Signing Identity
   Verifier* on the account, then create an identity validation (Individual or
   Organization) in the portal. Microsoft's docs say organization validation
   can take 1 to 30 business days.
4. **Certificate profile.** Once validated, create a **Public Trust** profile
   (not "Public Trust Test", which nothing trusts).
5. **Let GitHub Actions sign, without a password.** Create an app registration
   in Microsoft Entra ID and add a *federated credential* for GitHub Actions:
   - Organization `Gitmealez`, repository `rubin-buddy`, entity type *Branch*,
     branch `main` (subject `repo:Gitmealez/rubin-buddy:ref:refs/heads/main`).
   - Then give that app the role *Artifact Signing Certificate Profile Signer*
     on the signing account.
6. **Tell the repository.** In GitHub, Settings > Secrets and variables >
   Actions:
   - Secrets: `AZURE_CLIENT_ID` (the app's client ID), `AZURE_TENANT_ID`,
     `AZURE_SUBSCRIPTION_ID`.
   - Variables: `ARTIFACT_SIGNING_ENDPOINT` (step 2), `ARTIFACT_SIGNING_ACCOUNT`
     (the account name), `ARTIFACT_SIGNING_PROFILE` (the profile name).

## Then

1. Run **Actions > Signed Windows build > Run workflow** on `main`. It signs the
   current version and prints the certificate's subject in the run summary.
2. Commit that subject to `windows/signing.json`:

   ```json
   { "subject": "CN=Your Name, O=Your Name, L=City, S=State, C=US" }
   ```

   Copy it exactly as the run printed it. That commit is a release (it's under
   `windows/`), and its signed build is attached automatically.
3. From then on every installer and in-app update on Windows uses the signed
   build. On a PC with Smart App Control on, check that `rick.exe` starts.

If the subject ever changes (a renewed identity, a new profile), update
`windows/signing.json` in the same change: the workflow refuses to publish a
build whose signer doesn't match it, and installers would refuse it anyway.
