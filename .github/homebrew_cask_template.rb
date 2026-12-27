cask "flclash" do
  version "VERSION"

  on_macos do
    arch arm: "arm64", intel: "amd64"

    sha256 arm:   "ARM_SHA256",
           intel: "AMD_SHA256"

    url "https://github.com/go2world-icu/ToWorld/releases/download/v#{version}/ToWorld-#{version}-macos-#{arch}.dmg"
  end

  name "ToWorld"
  desc "Multi-platform proxy client based on the Concord core"
  homepage "https://github.com/go2world-icu/ToWorld"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on :macos

  app "ToWorld.app"

  postflight_steps do
    run "/usr/bin/xattr",
        args:           ["-rd", "com.apple.quarantine", "{{appdir}}/ToWorld.app"],
        writable_paths: ["ToWorld.app"],
        writable_base:  :appdir
  end

  uninstall quit: "com.follow.clash"

  zap trash: [
    "~/Library/Application Support/com.follow.clash",
    "~/Library/Caches/com.follow.clash",
    "~/Library/Preferences/com.follow.clash.plist",
    "~/Library/Saved Application State/com.follow.clash.savedState",
  ]
end
