cask "tidemarks" do
  arch arm: "arm64", intel: "x86_64"

  version "1.0.0"
  sha256 :no_check

  url "https://github.com/matiashenaol/tidemarks/releases/download/v#{version}/Tidemarks-#{version}-#{arch}.dmg"
  name "Tidemarks"
  desc "100% local two-way bookmark sync for Safari (iCloud), Chromium browsers, and Firefox"
  homepage "https://github.com/matiashenaol/tidemarks"

  depends_on macos: ">= :sonoma"

  app "Tidemarks.app"

  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-cr", "#{appdir}/Tidemarks.app"],
                   sudo: false
  end

  zap trash: [
    "~/Library/Application Support/Tidemarks",
    "~/Library/Preferences/app.tidemarks.macos.plist",
  ]
end
