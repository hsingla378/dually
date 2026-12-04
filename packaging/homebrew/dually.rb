# DRAFT Homebrew cask. Not submitted anywhere, and Dually is not in Homebrew yet.
#
# Homebrew's main cask repository only accepts apps that pass Gatekeeper, so this can be submitted
# (or put in a personal tap) only once there is a Developer ID signed, notarized release on GitHub.
# Before using it: set version and sha256 from the release's SHA256SUMS, then run
# `brew audit --new --cask dually` and `brew install --cask ./dually.rb`.
cask "dually" do
  version "0.1.0"
  sha256 "REPLACE_WITH_SHA256_OF_Dually-#{version}.dmg"

  url "https://github.com/hsingla378/dually/releases/download/v#{version}/Dually-#{version}.dmg"
  name "Dually"
  desc "Per-app volume, output, EQ and call anti-ducking in the menu bar"
  homepage "https://github.com/hsingla378/dually"

  livecheck do
    url :url
    strategy :github_latest
  end

  # Process taps need macOS 14.2; Homebrew can only express the major version.
  depends_on macos: ">= :sonoma"

  app "Dually.app"

  uninstall quit:       "io.github.hsingla378.dually",
            login_item: "Dually"

  zap trash: [
    "~/Library/Application Support/Dually",
    "~/Library/Preferences/io.github.hsingla378.dually.plist",
  ]
end
