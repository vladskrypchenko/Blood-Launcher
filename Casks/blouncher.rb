cask "blouncher" do
  version "0.4.1"
  sha256 "6694966a198c76818a270f82f45c78b625dc4f9592886b7b3bf7cbd9c4bd5e4a"

  url "https://github.com/vladskrypchenko/blouncher/releases/download/v#{version}/Blouncher-#{version}-arm64.zip"
  name "Blouncher"
  desc "Launcher with clipboard history, dictation, translation and keep-awake"
  homepage "https://github.com/vladskrypchenko/blouncher"

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :tahoe

  app "Blouncher.app"

  uninstall quit: "dev.blouncher.app"

  zap trash: [
    "~/.config/blouncher",
    "~/Library/Application Support/Blouncher",
  ]

  caveats <<~EOS
    Blouncher is not notarized by Apple, so macOS blocks the first launch.
    Allow it in System Settings > Privacy & Security > Open Anyway.
  EOS
end
