cask "blouncher" do
  version "0.8.0"
  sha256 "343e32c7d19471aa85a82d86e9cf381a1bc5e2c9b8cb1ccc05d0e2ddea0b376f"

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
