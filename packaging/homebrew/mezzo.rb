# DRAFT Homebrew cask. Not submitted anywhere.
#
# Homebrew's main cask repository only accepts apps that pass Gatekeeper, so this can be submitted
# (or put in a personal tap) only once there is a Developer ID signed, notarized release on GitHub.
# Before using it: replace OWNER with the GitHub account, set version and sha256 from the release's
# SHA256SUMS, then run `brew audit --new --cask mezzo` and `brew install --cask ./mezzo.rb`.
cask "mezzo" do
  version "0.1.0"
  sha256 "REPLACE_WITH_SHA256_OF_Mezzo-#{version}.dmg"

  url "https://github.com/OWNER/mezzo/releases/download/v#{version}/Mezzo-#{version}.dmg"
  name "Mezzo"
  desc "Per-app volume, routing, EQ and call anti-ducking in the menu bar"
  homepage "https://github.com/OWNER/mezzo"

  livecheck do
    url :url
    strategy :github_latest
  end

  # Process taps need macOS 14.2; Homebrew can only express the major version.
  depends_on macos: ">= :sonoma"

  app "Mezzo.app"

  uninstall quit:       "org.mezzo.Mezzo",
            login_item: "Mezzo"

  zap trash: [
    "~/Library/Application Support/Mezzo",
    "~/Library/Preferences/org.mezzo.Mezzo.plist",
  ]
end
