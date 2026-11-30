# Homebrew cask for Plume. Publish it in a tap repo named `homebrew-tap`
# (github.com/rupinder-developer/homebrew-tap, file Casks/plume.rb); then anyone can run:
#   brew install --cask rupinder-developer/tap/plume
# After each release, update `version` and `sha256` (release.sh prints the DMG's SHA-256 in dist/SHA256SUMS.txt).
cask "plume" do
  version "1.0.0"
  sha256 "REPLACE_WITH_SHA256_OF_Plume-#{version}.dmg"

  url "https://github.com/rupinder-developer/plume/releases/download/v#{version}/Plume-#{version}.dmg"
  name "Plume"
  desc "Rewrite selected text in any app with Claude Code, Codex, a local model or Apple Intelligence"
  homepage "https://rupinder-developer.github.io/plume/"

  livecheck do
    url :url
    strategy :github_latest
  end

  # Plume updates itself from GitHub Releases.
  auto_updates true
  depends_on macos: ">= :sonoma"

  app "Plume.app"

  uninstall quit: "app.plume.mac"

  zap trash: [
    "~/Library/Caches/app.plume.mac",
    "~/Library/Preferences/app.plume.mac.plist",
  ]
end
