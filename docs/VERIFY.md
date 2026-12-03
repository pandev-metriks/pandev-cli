# Verify that a file is PanDev's

Every file of a release is listed, with its SHA-256 and size, in the signed update manifest of
its channel:

| Channel | Manifest | Installers | Formula |
|---|---|---|---|
| prod | `update/prod.json` + `update/prod.json.sig` | `install.sh`, `install.ps1` | `Formula/pandev-cli-plugin.rb` |
| beta | `update/beta.json` + `update/beta.json.sig` | `install-experimental.sh`, `install-experimental.ps1` | `Formula/pandev-cli-plugin-beta.rb` |

The release archives are on the [Releases](https://github.com/pandev-metriks/pandev-cli/releases) page.

The manifest is signed with Ed25519. The signing key is kept in PanDev's key vault, outside
GitHub, and cannot be exported: someone who breaks into this repository can replace files here
but cannot sign them. The plugin checks the same signature before it installs an update.

---

## With PanDev installed

```bash
pandev verify <file>
```

It checks a release archive, an installer or a Homebrew formula against the signed manifests of
both channels and prints either `✓ Signature valid` with the release and the key that signed it,
or `✗` with the expected and the actual checksum.

- Only the current release of each channel is in its manifest. A file of an older release cannot
  be checked this way: that does not make it forged.
- Offline, put `<channel>.json` and `<channel>.json.sig` next to the file — `pandev verify` takes
  them from there.

Details and examples: [`pandev verify`](https://pandev-metrics.com/docs/setup/cli/updates#pandev-verify).

---

## Without PanDev

You need OpenSSL 3.0 or later: check the manifest's signature, then compare the file's SHA-256
with its entry in the manifest. The commands are in the documentation:
[Check a file by hand](https://pandev-metrics.com/docs/setup/cli/updates#check-a-file-by-hand).

**Take the public keys from the documentation site**
([Public keys](https://pandev-metrics.com/docs/setup/cli/updates#public-keys)), not from this
repository: whoever could replace a file here could replace a key printed here too.

The SHA-256 that GitHub shows next to each file on the Releases page only says the file has not
changed since it was uploaded. The signed manifest is what says PanDev published it.

---

## Found a mismatch?

If `pandev verify` or the manual check refuses an archive of the version the manifest names, or
an installer or formula downloaded together with the manifest, the file is not the one PanDev
published. Do not run it, and report it privately to **admin@pandev.io** — see
[SECURITY.md](../SECURITY.md).
