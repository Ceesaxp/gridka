cask "gridka" do
  version "1.4.0"
  sha256 "8ea12dee80ec7160277f8f478e6b9b9d266c60b2634ea06cdeff4ae4dfe64ae5"

  url "https://github.com/Ceesaxp/gridka/releases/download/v#{version}/Gridka-#{version}.dmg"
  name "Gridka"
  desc "Native macOS CSV viewer for very large files"
  homepage "https://github.com/Ceesaxp/gridka"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "Gridka.app"

  zap trash: [
    "~/Library/Caches/com.gridka.app",
    "~/Library/Containers/org.ceesaxp.gridka.app",
    "~/Library/Containers/org.ceesaxp.gridka.app.quicklook",
    "~/Library/Application Support/com.gridka.app",
    "~/Library/Preferences/org.ceesaxp.gridka.app.plist",
    "~/Library/Saved Application State/org.ceesaxp.gridka.app.savedState",
  ]
end
