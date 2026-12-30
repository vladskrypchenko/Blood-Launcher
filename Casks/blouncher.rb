cask "blouncher" do
  version "0.7.0"
  sha256 "ae9df5568e59424aa5c873d84c488b41082126dad148dbcff66d3d218c4a5817"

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
