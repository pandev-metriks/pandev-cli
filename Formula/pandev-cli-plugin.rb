# Formula template: pandev-cli-plugin (stable channel).
#
# Source of truth lives in the CLI repo at release/formula/pandev-cli-plugin.rb.
# The Production Release workflow renders it (replacing the @-tokens below) and
# commits the result to Formula/pandev-cli-plugin.rb in pandev-metriks/pandev-cli,
# and — during the transition period — verbatim to the legacy tap
# pandev-metriks/homebrew-pandev-cli so existing brew clients keep updating.
# Never edit the rendered copies by hand: the next release overwrites them.
#
# Tokens replaced by CI (do NOT pre-fill):
#   2.5.42           semantic version, e.g. 2.5.0
#   v2.5.42               release tag hosting the assets, e.g. v2.5.0
#   865784b7a4ae0f450c7df7ce7cf8816565cefee6fe977dbb930ba7864a1605ad / 2da57aa351f1df03ec3d117eccfaecac59ad1ba294902e6be8d4485dca1b39ee / c5525bfb07431ceea167e080367f008b21b6b9ed44df9651cf307204dd422ff7  asset checksums
class PandevCliPlugin < Formula
  desc "PanDev Metrics CLI"
  homepage "https://github.com/pandev-metriks/pandev-cli"
  version "2.5.42"

  # No dependencies, on purpose. Homebrew upgrades every outdated dependency of a formula it
  # installs (a dependency counts as installed only at its latest version) and then their
  # outdated dependents: one PanDev update upgraded jq, git and whatever depends on them on
  # someone else's machine. Nothing here runs jq; git is the system one — Homebrew itself needs
  # it (the Command Line Tools on macOS, the distro package on Linux).

  on_macos do
    if Hardware::CPU.intel?
      url "https://github.com/pandev-metriks/pandev-cli/releases/download/v2.5.42/pandev-cli-plugin_2.5.42_macOS_amd64.tar.gz"
      sha256 "865784b7a4ae0f450c7df7ce7cf8816565cefee6fe977dbb930ba7864a1605ad"
    else
      url "https://github.com/pandev-metriks/pandev-cli/releases/download/v2.5.42/pandev-cli-plugin_2.5.42_macOS_arm64.tar.gz"
      sha256 "2da57aa351f1df03ec3d117eccfaecac59ad1ba294902e6be8d4485dca1b39ee"
    end
  end

  on_linux do
    url "https://github.com/pandev-metriks/pandev-cli/releases/download/v2.5.42/pandev-cli-plugin_2.5.42_Linux_amd64.tar.gz"
    sha256 "c5525bfb07431ceea167e080367f008b21b6b9ed44df9651cf307204dd422ff7"
  end

  # No `conflicts_with "pandev-cli-plugin-beta"`: to check it, brew loads the beta formula,
  # and since Homebrew 6.0 it refuses to load a formula from an untrusted tap — installing
  # the stable one by its full name failed on that refusal (PDM-4862). The installer removes
  # the other channel before installing, and brew's own link step still refuses to overwrite
  # the other formula's `pandev`.

  def install
    libexec.install Dir["*"]
    bin.install_symlink libexec/"bin/pandev"
    bin.install_symlink libexec/"bin/pandev-cli-plugin"
  end

  def post_install
    # Create UPDATE_AVAILABLE marker to signal watcher.sh to update
    touch libexec/"UPDATE_AVAILABLE"
  end

  test do
    assert_match "version", shell_output("#{bin}/pandev status")
  end
end
