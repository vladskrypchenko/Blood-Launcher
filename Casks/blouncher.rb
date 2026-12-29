cask "blouncher" do
  version "0.6.0"
  sha256 "4f3a075eb52a6c4950d06a1b5a9860fdf830bf901fad1c82d217d79296009387"

  url "https://github.com/vladskrypchenko/Blood-Launcher/releases/download/v#{version}/Blouncher-#{version}-arm64.zip"
  name "Blouncher"
  desc "Launcher with clipboard history, dictation, translation and keep-awake"
  homepage "https://github.com/vladskrypchenko/Blood-Launcher"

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
