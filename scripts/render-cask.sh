#!/bin/bash
# Prints the Homebrew cask for a Wingman release.
#   scripts/render-cask.sh <version> <dmg-sha256> [owner/repo]
set -euo pipefail

VERSION="${1:?usage: render-cask.sh <version> <sha256> [owner/repo]}"
VERSION="${VERSION#v}"
SHA256="${2:?missing sha256}"
REPO="${3:-Imposter/wingman}"

[[ "$SHA256" =~ ^[0-9a-f]{64}$ ]] || { echo "invalid sha256: $SHA256" >&2; exit 1; }

cat <<CASK
cask "wingman" do
  version "${VERSION}"
  sha256 "${SHA256}"

  url "https://github.com/${REPO}/releases/download/v#{version}/Wingman-#{version}.dmg"
  name "Wingman"
  desc "Zone-based window manager for ultrawide displays, with Spaces support"
  homepage "https://github.com/${REPO}"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "Wingman.app"

  uninstall quit: "app.wingman.Wingman"

  zap trash: [
    "~/Library/Application Support/Wingman",
    "~/Library/Preferences/app.wingman.Wingman.plist",
  ]

  caveats <<~EOS
    Wingman moves windows with the Accessibility API. After the first launch,
    allow it under System Settings → Privacy & Security → Accessibility.

    If the release isn't notarized, macOS says it "could not verify Wingman"
    the first time: click Done, then Open Anyway in Privacy & Security.
  EOS
end
CASK
